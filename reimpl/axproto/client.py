"""Minimal probe client mirroring the recovered launch flow."""

from __future__ import annotations

import json
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass

from cryptography.hazmat.primitives.asymmetric import rsa

from .codec import (
    PROBE_PREFIX,
    EnvelopeError,
    make_nonce,
    validate_probe_payload,
    verify_envelope,
)

STATUS_OK = 0
STATUS_TIMEOUT = 60
STATUS_TRANSPORT = 65
STATUS_DENIED = 100


@dataclass
class ProbeResult:
    status: int
    ready: bool = False
    payload: dict | None = None
    detail: str = ""


class ProbeClient:
    def __init__(
        self,
        base_url: str,
        app_key: str,
        public_key: rsa.RSAPublicKey,
        timeout: float = 4.0,
    ):
        self.base_url = base_url.rstrip("/")
        self.app_key = app_key
        self.public_key = public_key
        self.timeout = timeout

    def probe(self) -> ProbeResult:
        nonce = make_nonce()
        query = urllib.parse.urlencode({"app_key": self.app_key, "nonce": nonce})
        url = f"{self.base_url}/api/v1/client/probe?{query}"
        request = urllib.request.Request(
            url,
            method="GET",
            headers={
                "Accept": "application/json",
                "Cache-Control": "no-cache",
                "X-App-Key": self.app_key,
                "X-Version": "1.4.1",
                "X-Protocol-Version": "3",
                "User-Agent": "Tips/1 CFNetwork/1496.0.7 Darwin/23.5.0",
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as resp:
                body = resp.read(0x2001)
                if resp.status != 200:
                    return ProbeResult(STATUS_TRANSPORT, detail=f"http {resp.status}")
        except urllib.error.HTTPError as exc:
            code = exc.code
            exc.close()
            return ProbeResult(STATUS_TRANSPORT, detail=f"http {code}")
        except TimeoutError:
            return ProbeResult(STATUS_TIMEOUT, detail="timeout")
        except OSError as exc:
            if "timed out" in str(exc).lower():
                return ProbeResult(STATUS_TIMEOUT, detail="timeout")
            return ProbeResult(STATUS_TRANSPORT, detail=str(exc))

        if len(body) > 0x2000:
            return ProbeResult(STATUS_TRANSPORT, detail="body too large")
        try:
            envelope = json.loads(body)
            verified = verify_envelope(envelope, nonce, self.public_key, PROBE_PREFIX)
            ready = validate_probe_payload(verified.payload, self.app_key)
        except EnvelopeError as exc:
            return ProbeResult(exc.status, detail=str(exc))
        except json.JSONDecodeError as exc:
            return ProbeResult(STATUS_TRANSPORT, detail=f"bad json: {exc}")

        return ProbeResult(
            STATUS_OK if ready else STATUS_DENIED,
            ready=ready,
            payload=verified.payload,
            detail="" if ready else "ready=false",
        )
