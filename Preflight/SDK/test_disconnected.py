from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from . import disconnected as check


class IsolationGuard(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)

    def run_fixture(self, code, timeout=3):
        return check.observe([sys.executable, "-c", code], self.path, timeout=timeout)

    def test_guard_prevents_launch(self):
        with patch.object(check, "require_offline", side_effect=check.OfflineUnconfirmed("online")):
            with self.assertRaisesRegex(check.OfflineUnconfirmed, "online"):
                self.run_fixture("raise SystemExit(0)")
        self.assertFalse((self.path/"observed").exists())

    def test_reconnect_stops_child(self):
        with patch.object(check, "require_offline", side_effect=[None, None, check.OfflineUnconfirmed("online")]):
            with self.assertRaisesRegex(check.OfflineUnconfirmed, "online"):
                self.run_fixture("import time; time.sleep(2); print('unexpected')")
        self.assertEqual((self.path/"observed").read_bytes(), b"")

    def test_unexpected_exit(self):
        with patch.object(check, "require_offline"):
            with self.assertRaisesRegex(check.OfflineUnconfirmed, "workflow failed"):
                self.run_fixture("raise SystemExit(1)")

    def test_timeout(self):
        with patch.object(check, "require_offline"):
            with self.assertRaisesRegex(check.OfflineUnconfirmed, "timed out"):
                self.run_fixture("import time; time.sleep(2)", timeout=0)

    def test_process_completion_checked(self):
        with patch.object(check, "require_offline") as guard:
            count, seconds = self.run_fixture("print('fixture')")
        self.assertEqual(count, guard.call_count)
        self.assertGreaterEqual(count, 2)
        self.assertGreater(seconds, 0)

    def test_signature_targets_bundle(self):
        with patch.object(check,"require_offline"), patch.object(check,"FIXTURE") as fixture, \
             patch.object(check, "sha256") as digest, patch.object(check.subprocess,"run") as verify:
            digest.return_value.hexdigest.return_value = check.CLIP
            fixture.read_bytes.return_value = b"local"
            verify.side_effect = check.OfflineUnconfirmed("before launch")
            with self.assertRaisesRegex(check.OfflineUnconfirmed, "before launch"):
                check.verify()
            verify.assert_called_once_with(["codesign","--verify","--strict",
                                            check.ROOT/".build/SoundLens.app"],check=True)
