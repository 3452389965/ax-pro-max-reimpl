"""Envelope codec, signature construction and payload validation.

Static evidence (1.6.0):
  FUN_10111b3a8  probe response validation
  FUN_10111effc  notice response validation
  CFString 0x101135500 = "AXNET-V1\\n%@\\n%@"
  CFString 0x101135980 = "AXUI-V1\\n%@\\n%@"
"""

from __future__ import annotations

import base64
import json
import time
import uuid
from dataclasses import dataclass
from typing import Any

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa

PROBE_PREFIX = "AXNET-V1"
NOTICE_PREFIX = "AXUI-V1"

PROBE_SCOPE = "ax.transport.probe"
NOTICE_SCOPE = "ax.ui.notice"

PROBE_WINDOW_SECONDS = 120.0
NOTICE_WINDOW_SECONDS = 300.0

MAX_PROBE_BODY = 0x2000
MAX_PROBE_PAYLOAD = 0x1000
MAX_NOTICE_BODY = 0x8000
MAX_NOTICE_PAYLOAD = 0x6000
MAX_SIGNATURE_CHARS = 0x400


class EnvelopeError(Exception):
    """Protocol failure with the status code the original would report."""

    def __init__(self, message: str, status: int = 100):
        super().__init__(message)
        self.status = status


def make_nonce() -> str:
    """32 hex chars: UUID string with dashes removed (FUN_10111ae34)."""
    return uuid.uuid4().hex


def canonical_json(obj: Any) -> str:
    """Compact JSON. Key order is preserved for dicts (insertion order)."""
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False)


def signed_message(prefix: str, payload: str, nonce: str) -> bytes:
    return f"{prefix}\n{payload}\n{nonce}".encode("utf-8")


def build_envelope(
    payload_obj: dict[str, Any],
    nonce: str,
    private_key: rsa.RSAPrivateKey,
    prefix: str,
    payload_override: str | None = None,
) -> dict[str, str]:
    payload = payload_override if payload_override is not None else canonical_json(payload_obj)
    signature = private_key.sign(
        signed_message(prefix, payload, nonce),
        padding.PSS(mgf=padding.MGF1(hashes.SHA256()), salt_length=32),
        hashes.SHA256(),
    )
    return {
        "nonce": nonce,
        "payload": payload,
        "signature": base64.b64encode(signature).decode("ascii"),
    }


@dataclass
class VerifiedEnvelope:
    payload_text: str
    payload: dict[str, Any]


def verify_envelope(
    envelope: dict[str, Any],
    expected_nonce: str,
    public_key: rsa.RSAPublicKey,
    prefix: str,
    now: float | None = None,
    max_payload: int | None = None,
) -> VerifiedEnvelope:
    if max_payload is None:
        max_payload = MAX_PROBE_PAYLOAD if prefix == PROBE_PREFIX else MAX_NOTICE_PAYLOAD
    if not isinstance(envelope, dict):
        raise EnvelopeError("envelope is not an object", 65)
    if len(envelope) != 3:
        raise EnvelopeError("envelope must have exactly 3 keys", 65)

    nonce = envelope.get("nonce")
    payload = envelope.get("payload")
    signature = envelope.get("signature")

    if not isinstance(nonce, str) or len(nonce) != 32:
        raise EnvelopeError("nonce must be 32 chars", 65)
    if nonce != expected_nonce:
        raise EnvelopeError("nonce mismatch", 100)
    if not isinstance(payload, str) or len(payload.encode("utf-8")) > max_payload:
        raise EnvelopeError("payload too large", 65)
    if not isinstance(signature, str) or len(signature) > MAX_SIGNATURE_CHARS:
        raise EnvelopeError("signature too large", 65)

    try:
        sig = base64.b64decode(signature, validate=True)
    except Exception as exc:  # noqa: BLE001
        raise EnvelopeError(f"signature is not base64: {exc}", 65) from exc

    try:
        public_key.verify(
            sig,
            signed_message(prefix, payload, nonce),
            padding.PSS(mgf=padding.MGF1(hashes.SHA256()), salt_length=32),
            hashes.SHA256(),
        )
    except InvalidSignature as exc:
        raise EnvelopeError("signature verification failed", 100) from exc

    try:
        obj = json.loads(payload)
    except json.JSONDecodeError as exc:
        raise EnvelopeError("payload is not JSON", 65) from exc
    if not isinstance(obj, dict):
        raise EnvelopeError("payload must be an object", 65)
    return VerifiedEnvelope(payload_text=payload, payload=obj)


def validate_probe_payload(
    payload: dict[str, Any],
    expected_app_key: str,
    now: float | None = None,
) -> bool:
    now = time.time() if now is None else now
    if len(payload) != 5:
        raise EnvelopeError("probe payload must have exactly 5 keys", 65)
    schema = payload.get("schema")
    if not isinstance(schema, int) or isinstance(schema, bool):
        raise EnvelopeError("schema must be an integer", 65)
    if payload.get("scope") != PROBE_SCOPE:
        raise EnvelopeError("scope mismatch", 100)
    if payload.get("app_key") != expected_app_key:
        raise EnvelopeError("app_key mismatch", 100)
    ready = payload.get("ready")
    if isinstance(ready, bool):
        pass
    elif isinstance(ready, int) and ready in (0, 1):
        ready = bool(ready)
    else:
        raise EnvelopeError("ready must be boolean", 65)
    issued_at = payload.get("issued_at")
    if not isinstance(issued_at, (int, float)) or isinstance(issued_at, bool):
        raise EnvelopeError("issued_at must be numeric", 65)
    if abs(now - float(issued_at)) > PROBE_WINDOW_SECONDS:
        raise EnvelopeError("issued_at outside 120s window", 100)
    return ready


NOTICE_TEXT_FIELDS = ("title", "badge", "content", "button")


def normalize_notice(notice: dict[str, Any]) -> dict[str, Any]:
    """Mirror the Swift `decodeIfPresent ?? default` rules for the five fields.

    Missing fields fall back to 0 / ""; a present field with the wrong JSON
    type is a format error (65), matching `AXNotice.init(from:)`.
    """
    revision = notice.get("revision", 0)
    if isinstance(revision, bool) or not isinstance(revision, int):
        raise EnvelopeError("notice.revision must be an integer", 65)
    out: dict[str, Any] = {"revision": revision}
    for name in NOTICE_TEXT_FIELDS:
        value = notice.get(name, "")
        if not isinstance(value, str):
            raise EnvelopeError(f"notice.{name} must be a string", 65)
        out[name] = value
    return out


def validate_notice_payload(payload: dict[str, Any], now: float | None = None) -> dict[str, Any]:
    now = time.time() if now is None else now
    schema = payload.get("schema")
    if not isinstance(schema, int) or isinstance(schema, bool):
        raise EnvelopeError("schema must be an integer", 65)
    if payload.get("scope") != NOTICE_SCOPE:
        raise EnvelopeError("scope mismatch", 100)
    issued_at = payload.get("issued_at")
    if not isinstance(issued_at, (int, float)) or isinstance(issued_at, bool):
        raise EnvelopeError("issued_at must be numeric", 65)
    if abs(now - float(issued_at)) > NOTICE_WINDOW_SECONDS:
        raise EnvelopeError("issued_at outside 300s window", 100)
    notice = payload.get("notice")
    if not isinstance(notice, dict):
        raise EnvelopeError("notice must be an object", 65)
    return normalize_notice(notice)


def load_public_key(path: str) -> rsa.RSAPublicKey:
    with open(path, "rb") as fh:
        key = serialization.load_pem_public_key(fh.read())
    if not isinstance(key, rsa.RSAPublicKey):
        raise TypeError("not an RSA public key")
    return key


def load_private_key(path: str) -> rsa.RSAPrivateKey:
    with open(path, "rb") as fh:
        key = serialization.load_pem_private_key(fh.read(), password=None)
    if not isinstance(key, rsa.RSAPrivateKey):
        raise TypeError("not an RSA private key")
    return key
