#!/usr/bin/env python3
"""Cross-check GeneratedTestKey.swift, public_key.pem, fixtures_meta.json.

Catches the failure mode where gen_fixtures.py rotates the key but one of the
three copies is stale — every Swift XCTest would then fail signature checks.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import sys

from cryptography.hazmat.primitives import serialization

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
TESTS = os.path.join(ROOT, "Tests", "AXKitTests")
FIXTURES = os.path.join(TESTS, "Fixtures")


def main() -> int:
    swift = open(os.path.join(TESTS, "GeneratedTestKey.swift"), encoding="utf-8").read()
    meta = json.load(open(os.path.join(FIXTURES, "fixtures_meta.json"), encoding="utf-8"))

    b64 = re.search(r'spkiBase64 = "([^"]+)"', swift).group(1)
    swift_der = base64.b64decode(b64)
    swift_sha = hashlib.sha256(swift_der).hexdigest()

    pem = open(os.path.join(FIXTURES, "public_key.pem"), "rb").read()
    key = serialization.load_pem_public_key(pem)
    pem_der = key.public_bytes(
        serialization.Encoding.DER,
        serialization.PublicFormat.SubjectPublicKeyInfo,
    )
    pem_sha = hashlib.sha256(pem_der).hexdigest()

    nonce = re.search(r'nonce = "([^"]+)"', swift).group(1)
    issued_at = float(re.search(r"issuedAt: Double = ([0-9.]+)", swift).group(1))

    checks = [
        ("swift spki == fixtures_meta.spki_sha256", swift_sha == meta["spki_sha256"]),
        ("pem spki == fixtures_meta.spki_sha256", pem_sha == meta["spki_sha256"]),
        ("swift nonce == fixtures_meta.nonce", nonce == meta["nonce"]),
        ("swift issuedAt == fixtures_meta.issued_at", issued_at == meta["issued_at"]),
    ]
    for label, ok in checks:
        print(("PASS " if ok else "FAIL ") + label)
    if not all(ok for _, ok in checks):
        print("run tools/gen_fixtures.py to regenerate all three copies")
        return 1
    print(f"key sha256 {swift_sha}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
