"""KV channel helpers.

Evidence: FUN_101114c4c (response frames), FUN_101114a60 (request canonical form).
"""

from __future__ import annotations

import base64
import binascii
import json

KV_RESPONSE_HEADER = "KVRESP-V1"
KV_LAUNCH_HEADER = "KVLAUNCH-V1"
KV_REQUEST_HEADER = "KVREQ-V3"

KV_APP_KEY_PLACEHOLDER = "ak_131ac113-bc18-4f18-9"
KV_APP_KEY_REAL = "ak_opus_card_152_20261101"


class KVError(Exception):
    pass


def encode_kv_frame(header: str, blob: bytes) -> bytes:
    return header.encode("ascii") + b"\n" + base64.b64encode(blob)


def decode_kv_frame(frame: bytes, max_len: int = 0x4000) -> bytes:
    if frame.startswith(KV_RESPONSE_HEADER.encode() + b"\n"):
        body = frame[len(KV_RESPONSE_HEADER) + 1:]
    elif frame.startswith(KV_LAUNCH_HEADER.encode() + b"\n"):
        body = frame[len(KV_LAUNCH_HEADER) + 1:]
    else:
        raise KVError("unknown KV frame header")
    try:
        blob = base64.b64decode(body, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise KVError(f"bad base64: {exc}") from exc
    if len(blob) > max_len:
        raise KVError("KV blob too large")
    return blob


def kv_request_canonical(lines: list[str]) -> str:
    """Apply the 8-line KVREQ-V3 rewrite from FUN_101114a60."""
    if len(lines) != 8:
        raise KVError("KVREQ must have 8 lines")
    if lines[0] != KV_REQUEST_HEADER:
        raise KVError("line 0 must be KVREQ-V3")
    if "/api/v1/app/" not in lines[2]:
        raise KVError("line 2 must contain /api/v1/app/")
    if lines[3] != KV_APP_KEY_PLACEHOLDER:
        raise KVError("line 3 must be the placeholder app key")
    out = list(lines)
    out[3] = KV_APP_KEY_REAL
    return "\n".join(out)


def kv_payload_json(blob: bytes) -> dict:
    try:
        obj = json.loads(blob)
    except json.JSONDecodeError as exc:
        raise KVError(f"KV blob is not JSON: {exc}") from exc
    if not isinstance(obj, dict):
        raise KVError("KV blob must be an object")
    return obj
