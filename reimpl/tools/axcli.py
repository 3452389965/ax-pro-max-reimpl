#!/usr/bin/env python3
"""Command-line probe / notice client for the AX protocol reference impl.

Examples:
  python reimpl/tools/axcli.py --base http://127.0.0.1:8765 \
      --pubkey-file reimpl/tools/mockserver/keys/test_rsa_2048.pub.pem

  python reimpl/tools/axcli.py --base https://spacex.xiaoyu.blog \
      --pubkey <base64 PKCS#1 or SPKI> --notice
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, ROOT)

from axproto import NoticeClient, ProbeClient  # noqa: E402

SPKI_PREFIX_2048 = bytes.fromhex(
    "30820122300d06092a864886f70d01010105000382010f00"
)


def load_key(args) -> rsa.RSAPublicKey:
    if args.pubkey_file:
        with open(args.pubkey_file, "rb") as fh:
            key = serialization.load_pem_public_key(fh.read())
    else:
        der = base64.b64decode(args.pubkey, validate=True)
        try:
            key = serialization.load_der_public_key(der)
        except ValueError:
            # 270-byte PKCS#1 RSAPublicKey: wrap in SPKI.
            key = serialization.load_der_public_key(SPKI_PREFIX_2048 + der)
    if not isinstance(key, rsa.RSAPublicKey):
        raise SystemExit("not an RSA public key")
    return key


def main() -> int:
    parser = argparse.ArgumentParser(description="AX protocol CLI")
    parser.add_argument("--base", required=True, help="http(s)://host[:port]")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--pubkey", help="base64 DER (SPKI or PKCS#1)")
    group.add_argument("--pubkey-file", help="PEM public key path")
    parser.add_argument("--app-key", default="ak_opus_card_152_20261101")
    parser.add_argument("--timeout", type=float, default=4.0)
    parser.add_argument("--notice", action="store_true", help="also fetch the notice")
    parser.add_argument("--json", action="store_true", help="machine-readable output")
    args = parser.parse_args()

    key = load_key(args)
    probe = ProbeClient(args.base, args.app_key, key, timeout=args.timeout).probe()
    output = {
        "probe": {
            "status": probe.status,
            "ready": probe.ready,
            "detail": probe.detail,
        }
    }
    exit_code = 0 if probe.status == 0 else probe.status

    if args.notice:
        store: dict = {}
        notice = NoticeClient(
            args.base, args.app_key, key, timeout=args.timeout, revision_store=store
        ).fetch()
        output["notice"] = {
            "status": notice.status,
            "detail": notice.detail,
            "revision": (notice.notice or {}).get("revision"),
            "title": (notice.notice or {}).get("title"),
            "button": (notice.notice or {}).get("button"),
        }
        if notice.status != 0:
            exit_code = notice.status

    if args.json:
        print(json.dumps(output, ensure_ascii=False, indent=2))
    else:
        p = output["probe"]
        print(f"probe : status={p['status']} ready={p['ready']} {p['detail']}".rstrip())
        if args.notice:
            n = output["notice"]
            print(f"notice: status={n['status']} revision={n['revision']} title={n['title']!r} {n['detail']}".rstrip())
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
