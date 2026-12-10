"""Protocol conformance tests: reference client <-> mock server.

Run: python -m unittest discover -s reimpl/tests -v
"""

import json
import os
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request

from cryptography.hazmat.primitives import serialization

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.join(ROOT, "tools", "mockserver"))

from axproto import (  # noqa: E402
    NOTICE_PREFIX,
    EnvelopeError,
    NoticeClient,
    ProbeClient,
    build_envelope,
    decode_kv_frame,
    encode_kv_frame,
    kv_request_canonical,
    make_nonce,
    validate_notice_payload,
    verify_envelope,
)
from axproto.client import STATUS_DENIED, STATUS_OK, STATUS_TIMEOUT  # noqa: E402
from axproto.notice import STATUS_TRANSPORT as NOTICE_TRANSPORT  # noqa: E402
from axproto.codec import PROBE_PREFIX, PROBE_SCOPE  # noqa: E402
from server import make_server  # noqa: E402


class ProtocolTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.key_path = os.path.join(cls.tmp.name, "test_rsa.pem")
        cls.server = make_server("127.0.0.1", 0, cls.key_path)
        cls.port = cls.server.server_address[1]
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = f"http://127.0.0.1:{cls.port}"
        cls.private_key = cls.server.state.private_key
        cls.public_key = cls.private_key.public_key()
        cls.public_pem = cls.public_key.public_bytes(
            serialization.Encoding.PEM,
            serialization.PublicFormat.SubjectPublicKeyInfo,
        )
        cls.client = ProbeClient(cls.base, "ak_opus_card_152_20261101", cls.public_key, timeout=1.0)

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.tmp.cleanup()

    def setUp(self):
        self.server.state.scenario = "ok"
        self.server.state.slow_seconds = 0.5

    def _get_json(self, path):
        with urllib.request.urlopen(self.base + path, timeout=3) as resp:
            return json.loads(resp.read())

    def test_probe_ok(self):
        result = self.client.probe()
        self.assertEqual(result.status, STATUS_OK)
        self.assertTrue(result.ready)
        self.assertEqual(result.payload["scope"], PROBE_SCOPE)

    def test_probe_denied(self):
        self.server.state.scenario = "denied"
        result = self.client.probe()
        self.assertEqual(result.status, STATUS_DENIED)
        self.assertFalse(result.ready)

    def test_probe_bad_signature(self):
        self.server.state.scenario = "bad_signature"
        result = self.client.probe()
        self.assertEqual(result.status, STATUS_DENIED)
        self.assertIn("signature", result.detail)

    def test_probe_nonce_mismatch(self):
        self.server.state.scenario = "nonce_mismatch"
        result = self.client.probe()
        self.assertEqual(result.status, STATUS_DENIED)
        self.assertIn("nonce", result.detail)

    def test_probe_stale_issued_at(self):
        self.server.state.scenario = "stale"
        result = self.client.probe()
        self.assertEqual(result.status, STATUS_DENIED)
        self.assertIn("window", result.detail)

    def test_probe_wrong_scope(self):
        self.server.state.scenario = "wrong_scope"
        result = self.client.probe()
        self.assertEqual(result.status, STATUS_DENIED)
        self.assertIn("scope", result.detail)

    def test_probe_timeout(self):
        self.server.state.scenario = "slow"
        self.server.state.slow_seconds = 0.6
        fast = ProbeClient(self.base, "ak_opus_card_152_20261101", self.public_key, timeout=0.15)
        result = fast.probe()
        self.assertEqual(result.status, STATUS_TIMEOUT)

    def test_notice_roundtrip(self):
        nonce = make_nonce()
        data = self._get_json(f"/api/v1/client/notice?nonce={nonce}")
        verified = verify_envelope(data, nonce, self.public_key, NOTICE_PREFIX)
        notice = validate_notice_payload(verified.payload)
        self.assertEqual(notice["revision"], 3)
        self.assertEqual(notice["button"], "OK")

    def test_notice_client_ok(self):
        client = NoticeClient(self.base, "ak_opus_card_152_20261101", self.public_key, timeout=1.0)
        result = client.fetch()
        self.assertEqual(result.status, STATUS_OK)
        self.assertEqual(result.notice["revision"], 3)
        self.assertEqual(result.notice["title"], "AX Pro Max 1.6.0")
        self.assertEqual(result.notice["button"], "OK")
        self.assertEqual(result.payload["scope"], "ax.ui.notice")

    def test_notice_client_stale_revision(self):
        store = {"revision": 4}
        client = NoticeClient(
            self.base,
            "ak_opus_card_152_20261101",
            self.public_key,
            timeout=1.0,
            revision_store=store,
        )
        result = client.fetch()
        self.assertEqual(result.status, STATUS_DENIED)
        self.assertIn("stale revision 3 < 4", result.detail)
        self.assertEqual(store["revision"], 4)

    def test_notice_client_caches_revision(self):
        store = {}
        client = NoticeClient(
            self.base,
            "ak_opus_card_152_20261101",
            self.public_key,
            timeout=1.0,
            revision_store=store,
        )
        result = client.fetch()
        self.assertEqual(result.status, STATUS_OK)
        self.assertEqual(store["revision"], 3)
        self.assertIn("AX Pro Max", store["payload"])

    def test_notice_client_replay_is_transport_error(self):
        client = NoticeClient(
            self.base,
            "ak_opus_card_152_20261101",
            self.public_key,
            timeout=1.0,
            nonce_provider=lambda: "0123456789abcdef0123456789abcdef",
        )
        self.assertEqual(client.fetch().status, STATUS_OK)
        second = client.fetch()
        self.assertEqual(second.status, NOTICE_TRANSPORT)
        self.assertIn("409", second.detail)

    def test_replay_rejected(self):
        nonce = make_nonce()
        self._get_json(f"/api/v1/client/probe?app_key=ak_opus_card_152_20261101&nonce={nonce}")
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self._get_json(f"/api/v1/client/probe?app_key=ak_opus_card_152_20261101&nonce={nonce}")
        ctx.exception.close()
        self.assertEqual(ctx.exception.code, 409)

    def test_envelope_key_count(self):
        nonce = make_nonce()
        env = build_envelope({"a": 1}, nonce, self.private_key, PROBE_PREFIX)
        env["extra"] = "x"
        with self.assertRaises(EnvelopeError):
            verify_envelope(env, nonce, self.public_key, PROBE_PREFIX)

    def test_payload_swap_detected(self):
        nonce = make_nonce()
        env = build_envelope(
            {
                "schema": 1,
                "scope": PROBE_SCOPE,
                "app_key": "ak_opus_card_152_20261101",
                "ready": True,
                "issued_at": int(time.time()),
            },
            nonce,
            self.private_key,
            PROBE_PREFIX,
        )
        env["payload"] = env["payload"].replace("true", "false")
        with self.assertRaises(EnvelopeError) as ctx:
            verify_envelope(env, nonce, self.public_key, PROBE_PREFIX)
        self.assertEqual(ctx.exception.status, 100)

    def test_kv_frame_roundtrip(self):
        blob = b'{"theme":"dark","revision":7}'
        frame = encode_kv_frame("KVRESP-V1", blob)
        self.assertTrue(frame.startswith(b"KVRESP-V1\n"))
        self.assertEqual(decode_kv_frame(frame), blob)

    def test_kv_request_rewrite(self):
        lines = [
            "KVREQ-V3",
            "1700000000",
            "/api/v1/app/config",
            "ak_131ac113-bc18-4f18-9",
            "nonce",
            "scope",
            "deadbeef",
            "",
        ]
        out = kv_request_canonical(lines)
        self.assertIn("ak_opus_card_152_20261101", out)
        self.assertNotIn("ak_131ac113-bc18-4f18-9", out)
        self.assertEqual(len(out.split("\n")), 8)


if __name__ == "__main__":
    unittest.main(verbosity=2)
