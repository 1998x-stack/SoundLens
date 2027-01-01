import subprocess
import unittest
from unittest.mock import patch

from Preflight.SDK import offline


class OfflineChecks(unittest.TestCase):
    def test_refuse_reachable_or_unknown_before_launch(self):
        for entry in ["Reachable", "", "Reachable,Transient Connection", "Unknown"]:
            for pair in [(entry, "Not Reachable"), ("Not Reachable", entry)]:
                with self.subTest(pair=pair), patch.object(offline, "route", side_effect=pair), \
                     patch.object(offline, "synthetic") as probe:
                    with self.assertRaises(offline.OfflineUnconfirmed):
                        offline.verify()
                    probe.assert_not_called()

    def test_reconnected_after_start(self):
        with patch.object(offline, "route", side_effect=["Not Reachable"]*3 + ["Reachable"]), \
             patch.object(offline, "synthetic") as probe:
            with self.assertRaises(offline.OfflineUnconfirmed):
                offline.verify()
            probe.assert_called_once()

    def test_probe_must_succeed(self):
        with patch.object(offline, "route", return_value="Not Reachable"), \
             patch.object(offline, "synthetic", side_effect=subprocess.CalledProcessError(1,"probe")):
            with self.assertRaises(subprocess.CalledProcessError):
                offline.verify()
