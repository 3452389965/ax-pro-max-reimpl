#!/usr/bin/env python3
"""AX Pro Max mock server (stdlib HTTP + cryptography).

Implements the two recovered endpoints:
  GET /api/v1/client/probe?app_key=..&nonce=..
  GET /api/v1/client/notice?nonce=..

Scenarios: ok | denied | bad_signature | nonce_mismatch | stale | wrong_scope | slow
Control:   POST /admin/scenario  {"name": "..."} ; GET /admin/state

The signing key is a locally generated TEST key. It is unrelated to the key
embedded in the original app.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..")))

from axproto.codec import (  # noqa: E402
    NOTICE_PREFIX,
    NOTICE_SCOPE,
    PROBE_PREFIX,
    PROBE_SCOPE,
    build_envelope,
    canonical_json,
)

DEFAULT_APP_KEY = "ak_opus_card_152_20261101"

SCENARIOS = {
    "ok",
    "denied",
    "bad_signature",
    "nonce_mismatch",
    "stale",
    "wrong_scope",
    "slow",
}


def ensure_key(path: str) -> rsa.RSAPrivateKey:
    if os.path.exists(path):
        with open(path, "rb") as fh:
            key = serialization.load_pem_private_key(fh.read(), password=None)
        if not isinstance(key, rsa.RSAPrivateKey):
            raise TypeError("not an RSA key")
        return key
    os.makedirs(os.path.dirname(path), exist_ok=True)
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    with open(path, "wb") as fh:
        fh.write(
            key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
        )
    return key


class MockState:
    def __init__(self, private_key: rsa.RSAPrivateKey, app_key: str = DEFAULT_APP_KEY):
        self.private_key = private_key
        self.app_key = app_key
        self.scenario = "ok"
        self.seen_nonces: set[str] = set()
        self.lock = threading.Lock()
        self.requests: list[dict] = []
        self.slow_seconds = 6.0

    def note(self, path: str, query: dict[str, list[str]], headers: dict[str, str]):
        with self.lock:
            self.requests.append(
                {
                    "path": path,
                    "query": query,
                    "headers": headers,
                    "at": time.time(),
                }
            )

    def claim_nonce(self, nonce: str) -> bool:
        with self.lock:
            if nonce in self.seen_nonces:
                return False
            self.seen_nonces.add(nonce)
            return True


class Handler(BaseHTTPRequestHandler):
    server_version = "AXMock/1.0"
    protocol_version = "HTTP/1.1"

    @property
    def state(self) -> MockState:
        return self.server.state  # type: ignore[attr-defined]

    def log_message(self, fmt: str, *args):  # noqa: A003
        if os.environ.get("AXMOCK_VERBOSE"):
            super().log_message(fmt, *args)

    def _send_json(self, code: int, obj) -> None:
        body = json.dumps(obj, separators=(",", ":")).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionAbortedError, ConnectionResetError):
            pass

    def do_GET(self):  # noqa: N802
        parsed = urlparse(self.path)
        query = parse_qs(parsed.query)
        self.state.note(parsed.path, query, dict(self.headers))

        if parsed.path == "/api/v1/client/probe":
            return self._probe(query)
        if parsed.path == "/api/v1/client/notice":
            return self._notice(query)
        if parsed.path == "/admin/state":
            return self._send_json(
                200,
                {
                    "scenario": self.state.scenario,
                    "requests": len(self.state.requests),
                    "seen_nonces": len(self.state.seen_nonces),
                },
            )
        return self._send_json(404, {"error": "not found"})

    def do_POST(self):  # noqa: N802
        parsed = urlparse(self.path)
        length = int(self.headers.get("Content-Length", "0") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        if parsed.path == "/admin/scenario":
            try:
                data = json.loads(raw)
            except json.JSONDecodeError:
                return self._send_json(400, {"error": "bad json"})
            name = data.get("name")
            if name not in SCENARIOS:
                return self._send_json(400, {"error": "unknown scenario"})
            self.state.scenario = name
            if "slow_seconds" in data:
                self.state.slow_seconds = float(data["slow_seconds"])
            return self._send_json(200, {"scenario": name})
        return self._send_json(404, {"error": "not found"})

    def _probe(self, query):
        nonce = (query.get("nonce") or [""])[0]
        app_key = (query.get("app_key") or [self.state.app_key])[0]
        if len(nonce) != 32:
            return self._send_json(400, {"error": "nonce must be 32 chars"})
        if not self.state.claim_nonce(nonce):
            return self._send_json(409, {"error": "nonce replay"})

        scenario = self.state.scenario
        if scenario == "slow":
            time.sleep(self.state.slow_seconds)

        now = int(time.time())
        ready = scenario != "denied"
        payload = {
            "schema": 1,
            "scope": PROBE_SCOPE,
            "app_key": app_key,
            "ready": ready,
            "issued_at": now,
        }
        if scenario == "stale":
            payload["issued_at"] = now - 121
        if scenario == "wrong_scope":
            payload["scope"] = "ax.transport.other"

        envelope = build_envelope(payload, nonce, self.state.private_key, PROBE_PREFIX)
        if scenario == "bad_signature":
            envelope["signature"] = "AAAA" + envelope["signature"][4:]
        if scenario == "nonce_mismatch":
            envelope["nonce"] = "0" * 32

        return self._send_json(200, envelope)

    def _notice(self, query):
        nonce = (query.get("nonce") or [""])[0]
        if len(nonce) != 32:
            return self._send_json(400, {"error": "nonce must be 32 chars"})
        if not self.state.claim_nonce(nonce):
            return self._send_json(409, {"error": "nonce replay"})

        now = int(time.time())
        payload = {
            "schema": 1,
            "scope": NOTICE_SCOPE,
            "issued_at": now,
            "notice": {
                "revision": 3,
                "title": "AX Pro Max 1.6.0",
                "badge": "NEW",
                "content": "Mock notice: protocol conformance fixture.",
                "button": "OK",
            },
        }
        envelope = build_envelope(payload, nonce, self.state.private_key, NOTICE_PREFIX)
        return self._send_json(200, envelope)


class MockServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, addr, state: MockState):
        super().__init__(addr, Handler)
        self.state = state


def make_server(host: str, port: int, key_path: str, app_key: str = DEFAULT_APP_KEY):
    state = MockState(ensure_key(key_path), app_key)
    return MockServer((host, port), state)


def main() -> int:
    parser = argparse.ArgumentParser(description="AX Pro Max mock server")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument(
        "--key",
        default=os.path.join(os.path.dirname(__file__), "keys", "test_rsa_2048.pem"),
    )
    parser.add_argument("--app-key", default=DEFAULT_APP_KEY)
    parser.add_argument("--scenario", default="ok", choices=sorted(SCENARIOS))
    args = parser.parse_args()

    server = make_server(args.host, args.port, args.key, args.app_key)
    server.state.scenario = args.scenario
    pub = server.state.private_key.public_key().public_bytes(
        serialization.Encoding.PEM,
        serialization.PublicFormat.SubjectPublicKeyInfo,
    )
    pub_path = os.path.splitext(args.key)[0] + ".pub.pem"
    with open(pub_path, "wb") as fh:
        fh.write(pub)
    pub_der = server.state.private_key.public_key().public_bytes(
        serialization.Encoding.DER,
        serialization.PublicFormat.SubjectPublicKeyInfo,
    )

    print(f"listening on http://{args.host}:{server.server_address[1]}")
    print(f"public key: {pub_path}")
    print(f"public key SPKI base64: {base64.b64encode(pub_der).decode('ascii')}")
    print(f"scenario: {args.scenario}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
