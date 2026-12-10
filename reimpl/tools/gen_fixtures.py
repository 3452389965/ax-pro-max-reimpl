"""Generate signed protocol fixtures for the Swift test target.

The private key is generated in memory and never written to disk. Re-running
this script rotates the key, rewrites every fixture and regenerates
`GeneratedTestKey.swift`, so the test bundle always stays self-consistent.

Usage:
    python reimpl/tools/gen_fixtures.py
"""

from __future__ import annotations

import argparse
import base64
import json
import os

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa

APP_KEY = "ak_opus_card_152_20261101"
FIXED_NONCE = "0123456789abcdef0123456789abcdef"
OTHER_NONCE = "ffffffffffffffffffffffffffffffff"
FIXED_ISSUED_AT = 1765000000.0

PROBE_PREFIX = "AXNET-V1"
NOTICE_PREFIX = "AXUI-V1"
PROBE_SCOPE = "ax.transport.probe"
NOTICE_SCOPE = "ax.ui.notice"


def canonical_json(obj) -> str:
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False)


def sign(private_key: rsa.RSAPrivateKey, prefix: str, payload: str, nonce: str) -> bytes:
    message = f"{prefix}\n{payload}\n{nonce}".encode("utf-8")
    return private_key.sign(
        message,
        padding.PSS(mgf=padding.MGF1(hashes.SHA256()), salt_length=32),
        hashes.SHA256(),
    )


def envelope(private_key, prefix, payload_obj, nonce) -> dict:
    payload = canonical_json(payload_obj)
    signature = sign(private_key, prefix, payload, nonce)
    return {
        "nonce": nonce,
        "payload": payload,
        "signature": base64.b64encode(signature).decode("ascii"),
    }


def probe_payload(**overrides) -> dict:
    payload = {
        "schema": 1,
        "scope": PROBE_SCOPE,
        "app_key": APP_KEY,
        "ready": True,
        "issued_at": FIXED_ISSUED_AT,
    }
    payload.update(overrides)
    return payload


def notice_payload(notice=None, scope=NOTICE_SCOPE) -> dict:
    return {
        "schema": 1,
        "scope": scope,
        "issued_at": FIXED_ISSUED_AT,
        "notice": notice
        if notice is not None
        else {
            "revision": 3,
            "title": "AX Pro Max 1.6.0",
            "badge": "NEW",
            "content": "复刻版协议联调公告。",
            "button": "知道了",
        },
    }


def write_json(path: str, obj) -> None:
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(obj, fh, ensure_ascii=False, indent=2)
        fh.write("\n")


def main() -> int:
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.abspath(os.path.join(here, ".."))
    default_out = os.path.join(root, "Tests", "AXKitTests", "Fixtures")

    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default=default_out)
    args = parser.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    spki = key.public_key().public_bytes(
        serialization.Encoding.DER,
        serialization.PublicFormat.SubjectPublicKeyInfo,
    )
    spki_b64 = base64.b64encode(spki).decode("ascii")

    fixtures = {
        "probe_ok.json": envelope(key, PROBE_PREFIX, probe_payload(), FIXED_NONCE),
        "probe_denied.json": envelope(key, PROBE_PREFIX, probe_payload(ready=False), FIXED_NONCE),
        "probe_ready_number.json": envelope(key, PROBE_PREFIX, probe_payload(ready=1), FIXED_NONCE),
        "probe_stale.json": envelope(
            key, PROBE_PREFIX, probe_payload(issued_at=FIXED_ISSUED_AT - 121), FIXED_NONCE
        ),
        "probe_nonce_mismatch.json": envelope(key, PROBE_PREFIX, probe_payload(), OTHER_NONCE),
        "probe_extra_key.json": envelope(
            key, PROBE_PREFIX, probe_payload(extra="x"), FIXED_NONCE
        ),
        "probe_bad_schema_type.json": envelope(
            key, PROBE_PREFIX, probe_payload(schema="1"), FIXED_NONCE
        ),
        "notice_ok.json": envelope(key, NOTICE_PREFIX, notice_payload(), FIXED_NONCE),
        "notice_wrong_scope.json": envelope(
            key, NOTICE_PREFIX, notice_payload(scope="ax.ui.wrong"), FIXED_NONCE
        ),
        "notice_partial.json": envelope(
            key,
            NOTICE_PREFIX,
            notice_payload(notice={"revision": 4, "title": "部分字段"}),
            FIXED_NONCE,
        ),
    }

    for name, obj in fixtures.items():
        write_json(os.path.join(out, name), obj)

    # Same bytes as probe_ok, last signature byte flipped.
    bad = dict(fixtures["probe_ok.json"])
    raw = bytearray(base64.b64decode(bad["signature"]))
    raw[-1] ^= 0x01
    bad["signature"] = base64.b64encode(bytes(raw)).decode("ascii")
    write_json(os.path.join(out, "probe_bad_signature.json"), bad)

    # Body-size guard is checked before JSON parsing.
    write_json(
        os.path.join(out, "probe_oversize.json"),
        {"nonce": FIXED_NONCE, "payload": "x" * 8300, "signature": "AA=="},
    )

    kv_blob = b'{"theme":"dark","revision":7}'
    with open(os.path.join(out, "kv_resp.bin"), "wb") as fh:
        fh.write(b"KVRESP-V1\n" + base64.b64encode(kv_blob))
    with open(os.path.join(out, "kv_launch.bin"), "wb") as fh:
        fh.write(b"KVLAUNCH-V1\n" + base64.b64encode(kv_blob))

    with open(os.path.join(out, "public_key.pem"), "wb") as fh:
        fh.write(
            key.public_key().public_bytes(
                serialization.Encoding.PEM,
                serialization.PublicFormat.SubjectPublicKeyInfo,
            )
        )

    meta = {
        "app_key": APP_KEY,
        "nonce": FIXED_NONCE,
        "other_nonce": OTHER_NONCE,
        "issued_at": FIXED_ISSUED_AT,
        "spki_sha256": __import__("hashlib").sha256(spki).hexdigest(),
    }
    write_json(os.path.join(out, "fixtures_meta.json"), meta)

    swift = (
        "// Generated by tools/gen_fixtures.py — do not edit.\n"
        "enum AXTestKey {\n"
        f'    static let spkiBase64 = "{spki_b64}"\n'
        f'    static let nonce = "{FIXED_NONCE}"\n'
        f'    static let otherNonce = "{OTHER_NONCE}"\n'
        f"    static let issuedAt: Double = {FIXED_ISSUED_AT}\n"
        f'    static let appKey = "{APP_KEY}"\n'
        "}\n"
    )
    swift_path = os.path.join(root, "Tests", "AXKitTests", "GeneratedTestKey.swift")
    with open(swift_path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(swift)

    print(f"fixtures: {out}")
    print(f"swift key: {swift_path}")
    print(f"spki sha256: {meta['spki_sha256']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
