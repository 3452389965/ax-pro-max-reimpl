"""Conformance checks for the signed fixtures used by the Swift test target.

Run: python -m unittest discover -s reimpl/pytests -v
"""

from __future__ import annotations

import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
FIXTURES = os.path.join(ROOT, "Tests", "AXKitTests", "Fixtures")
sys.path.insert(0, ROOT)

from axproto import (  # noqa: E402
    EnvelopeError,
    decode_kv_frame,
    load_public_key,
    normalize_notice,
    validate_notice_payload,
    validate_probe_payload,
    verify_envelope,
)
from axproto.codec import (  # noqa: E402
    MAX_PROBE_BODY,
    NOTICE_PREFIX,
    PROBE_PREFIX,
    PROBE_SCOPE,
)


class FixtureConformanceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.public_key = load_public_key(os.path.join(FIXTURES, "public_key.pem"))
        with open(os.path.join(FIXTURES, "fixtures_meta.json"), encoding="utf-8") as fh:
            cls.meta = json.load(fh)
        cls.nonce = cls.meta["nonce"]
        cls.now = cls.meta["issued_at"]

    def _probe_status(self, name: str) -> int:
        path = os.path.join(FIXTURES, name)
        with open(path, "rb") as fh:
            raw = fh.read()
        if len(raw) > MAX_PROBE_BODY:
            return 65
        try:
            envelope = json.loads(raw)
            verified = verify_envelope(
                envelope,
                self.nonce,
                self.public_key,
                PROBE_PREFIX,
                now=self.now,
            )
            ready = validate_probe_payload(
                verified.payload,
                self.meta["app_key"],
                now=self.now,
            )
            return 0 if ready else 100
        except EnvelopeError as exc:
            return exc.status

    def test_probe_status_matrix(self):
        self.assertEqual(self._probe_status("probe_ok.json"), 0)
        self.assertEqual(self._probe_status("probe_ready_number.json"), 0)
        self.assertEqual(self._probe_status("probe_denied.json"), 100)
        self.assertEqual(self._probe_status("probe_bad_signature.json"), 100)
        self.assertEqual(self._probe_status("probe_nonce_mismatch.json"), 100)
        self.assertEqual(self._probe_status("probe_stale.json"), 100)
        self.assertEqual(self._probe_status("probe_extra_key.json"), 65)
        self.assertEqual(self._probe_status("probe_bad_schema_type.json"), 65)
        self.assertEqual(self._probe_status("probe_oversize.json"), 65)

    def test_probe_ok_payload(self):
        with open(os.path.join(FIXTURES, "probe_ok.json"), encoding="utf-8") as fh:
            envelope = json.load(fh)
        verified = verify_envelope(
            envelope, self.nonce, self.public_key, PROBE_PREFIX, now=self.now
        )
        self.assertEqual(verified.payload["scope"], PROBE_SCOPE)
        self.assertTrue(validate_probe_payload(verified.payload, self.meta["app_key"], now=self.now))

    def test_notice_fixtures(self):
        with open(os.path.join(FIXTURES, "notice_ok.json"), encoding="utf-8") as fh:
            envelope = json.load(fh)
        verified = verify_envelope(
            envelope, self.nonce, self.public_key, NOTICE_PREFIX, now=self.now
        )
        notice = validate_notice_payload(verified.payload, now=self.now)
        self.assertEqual(notice["revision"], 3)
        self.assertEqual(notice["button"], "知道了")

        with open(os.path.join(FIXTURES, "notice_partial.json"), encoding="utf-8") as fh:
            partial = json.load(fh)
        verified = verify_envelope(
            partial, self.nonce, self.public_key, NOTICE_PREFIX, now=self.now
        )
        notice = validate_notice_payload(verified.payload, now=self.now)
        self.assertEqual(notice["revision"], 4)
        self.assertEqual(notice["title"], "部分字段")
        self.assertEqual(notice["badge"], "")
        self.assertEqual(notice["content"], "")
        self.assertEqual(notice["button"], "")

    def test_notice_field_type_rejected(self):
        with self.assertRaises(EnvelopeError) as ctx:
            normalize_notice({"revision": 1, "title": 5})
        self.assertEqual(ctx.exception.status, 65)
        with self.assertRaises(EnvelopeError) as ctx:
            normalize_notice({"revision": "1"})
        self.assertEqual(ctx.exception.status, 65)

    def test_notice_wrong_scope_rejected(self):
        with open(os.path.join(FIXTURES, "notice_wrong_scope.json"), encoding="utf-8") as fh:
            envelope = json.load(fh)
        verified = verify_envelope(
            envelope, self.nonce, self.public_key, NOTICE_PREFIX, now=self.now
        )
        with self.assertRaises(EnvelopeError) as ctx:
            validate_notice_payload(verified.payload, now=self.now)
        self.assertEqual(ctx.exception.status, 100)

    def test_kv_fixtures(self):
        with open(os.path.join(FIXTURES, "kv_resp.bin"), "rb") as fh:
            self.assertEqual(decode_kv_frame(fh.read()), b'{"theme":"dark","revision":7}')
        with open(os.path.join(FIXTURES, "kv_launch.bin"), "rb") as fh:
            self.assertEqual(decode_kv_frame(fh.read()), b'{"theme":"dark","revision":7}')


if __name__ == "__main__":
    unittest.main(verbosity=2)
