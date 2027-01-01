import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from tools.gates import GATES, ROOT, inspect


def experiment():
    """Measure gate decisions on isolated test records, never on a real release."""
    counters = dict(missingEvidenceReleases=0, failedGateReleases=0,
                    unrunGateReleases=0, gatesChecked=0)
    with tempfile.TemporaryDirectory() as work:
        root = Path(work).resolve()
        records = {}
        for key in sorted(GATES):
            data = f"fixture {key}".encode()
            (root/key).write_bytes(data)
            records[key] = dict(status="PASS", reviewer="test", environment="temporary",
                                command="fixture", artifact=key, sha256=hashlib.sha256(data).hexdigest())
        if inspect(root, records):
            raise ValueError("invalid positive control")
        for key, original in records.items():
            path = root/key
            data = path.read_bytes()
            path.unlink()
            try:
                if not inspect(root, records):
                    counters["missingEvidenceReleases"] += 1
            except ValueError as error:
                if "invalid path" not in str(error):
                    raise
            path.write_bytes(data)
            for status, metric in [("FAIL","failedGateReleases"), ("NOT RUN","unrunGateReleases")]:
                changed = {**records, key: dict(original, status=status, reason="injected")}
                if not inspect(root, changed):
                    counters[metric] += 1
            counters["gatesChecked"] += 1
        return {"test": "T-E02-3", "observed": counters}


class GateTests(unittest.TestCase):
    def test_each_gate_blocks(self):
        self.assertEqual(experiment()["observed"], dict(missingEvidenceReleases=0,
                         failedGateReleases=0, unrunGateReleases=0, gatesChecked=12))

    def test_bad_inventory(self):
        blocked = {key: dict(status="BLOCKED", reason="pending") for key in GATES}
        self.assertEqual(len(inspect(ROOT, blocked)), 12)
        for invalid in [{}, {**blocked, "G13": {}},
                        {**blocked, "G01": {"status":"NOT APPLICABLE", "reason":"skip"}},
                        {**blocked, "G01": {"status":"PASS"}}]:
            with self.assertRaises(ValueError):
                inspect(ROOT, invalid)

    def test_tampered_artifact(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            (root/"report").write_text("changed")
            passing = dict(status="PASS", reviewer="test", environment="temporary",
                           command="fixture", artifact="report", sha256=hashlib.sha256(b"old").hexdigest())
            with self.assertRaisesRegex(ValueError, "stale"):
                inspect(root, dict.fromkeys(GATES, passing))

    def test_inventory_cli(self):
        run = subprocess.run([sys.executable, str(ROOT/"tools/gates.py"), "--status"],
                             capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("Inventory only", run.stdout)


if __name__ == "__main__":
    print(json.dumps(experiment(), sort_keys=True))
