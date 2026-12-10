"""Notice client mirroring FUN_10111d184 / FUN_10111effc.

Single GET, AXUI-V1 signed envelope, ax.ui.notice scope, ±300 s window and
monotonic revision caching. See PROTOCOL.md §3.
"""

from __future__ import annotations

import json
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from typing import Callable, MutableMapping

from cryptography.hazmat.primitives.asymmetric import rsa

from .codec import (
    MAX_NOTICE_BODY,
    NOTICE_PREFIX,
    EnvelopeError,
    make_nonce,
    validate_notice_payload,
    verify_envelope,
)

STATUS_OK = 0
STATUS_TIMEOUT = 60
STATUS_TRANSPORT = 65
STATUS_DENIED = 100


@dataclass
class NoticeResult:
    status: int
    notice: dict | None = None
    payload: dict | None = None
    detail: str = ""


class NoticeClient:
    def __init__(
        self,
        base_url: str,
        app_key: str,
        public_key: rsa.RSAPublicKey,
        timeout: float = 4.0,
        revision_store: MutableMapping[str, object] | None = None,
        nonce_provider: Callable[[], str] = make_nonce,
        version: str = "1.4.1",
        protocol_version: str = "3",
    ):
        self.base_url = base_url.rstrip("/")
        self.app_key = app_key
        self.public_key = public_key
        self.timeout = timeout
        self.revision_store = revision_store
        self.nonce_provider = nonce_provider
        self.version = version
        self.protocol_version = protocol_version

    def fetch(self) -> NoticeResult:
        nonce = self.nonce_provider()
        query = urllib.parse.urlencode({"nonce": nonce})
        url = f"{self.base_url}/api/v1/client/notice?{query}"
        request = urllib.request.Request(
            url,
            method="GET",
            headers={
                "Accept": "application/json",
                "Cache-Control": "no-cache",
                "X-App-Key": self.app_key,
                "X-Version": self.version,
                "X-Protocol-Version": self.protocol_version,
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as resp:
                body = resp.read(MAX_NOTICE_BODY + 1)
                if resp.status != 200:
                    return NoticeResult(STATUS_TRANSPORT, detail=f"http {resp.status}")
        except urllib.error.HTTPError as exc:
            code = exc.code
            exc.close()
            return NoticeResult(STATUS_TRANSPORT, detail=f"http {code}")
        except TimeoutError:
            return NoticeResult(STATUS_TIMEOUT, detail="timeout")
        except OSError as exc:
            if "timed out" in str(exc).lower():
                return NoticeResult(STATUS_TIMEOUT, detail="timeout")
            return NoticeResult(STATUS_TRANSPORT, detail=str(exc))

        if len(body) > MAX_NOTICE_BODY:
            return NoticeResult(STATUS_TRANSPORT, detail="body too large")
        try:
            envelope = json.loads(body)
            if not isinstance(envelope, dict):
                return NoticeResult(STATUS_TRANSPORT, detail="envelope is not an object")
            verified = verify_envelope(envelope, nonce, self.public_key, NOTICE_PREFIX)
            notice = validate_notice_payload(verified.payload)
        except EnvelopeError as exc:
            return NoticeResult(exc.status, detail=str(exc))
        except json.JSONDecodeError as exc:
            return NoticeResult(STATUS_TRANSPORT, detail=f"bad json: {exc}")

        if self.revision_store is not None:
            previous = int(self.revision_store.get("revision", 0))
            if notice["revision"] < previous:
                return NoticeResult(
                    STATUS_DENIED,
                    detail=f"stale revision {notice['revision']} < {previous}",
                )
            self.revision_store["revision"] = notice["revision"]
            self.revision_store["payload"] = verified.payload_text

        return NoticeResult(STATUS_OK, notice=notice, payload=verified.payload)
