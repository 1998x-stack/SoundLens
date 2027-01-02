"""Replay an interrupted journal at two durability boundaries in a disposable repo."""
from contextlib import chdir
import fcntl
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from tools.state import BRANCH, ROOT, Journal, git

SCRIPT = Path(__file__).resolve().with_name("state.py")
CHILD = """
import fcntl, os, sys
sys.path.insert(0, sys.argv[1])
from state import ROOT, Journal
with (ROOT/'lock').open('a') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    journal = Journal()
    if sys.argv[2] == 'after-append':
        journal.save = lambda: os._exit(71)
    else:
        replace = os.replace
        def interrupted(src,dest):
            if dest == ROOT/'checkpoint.json':
                os._exit(72)
            replace(src,dest)
        os.replace = interrupted
    journal.record('STEP','VALIDATING',commands=['true'])
"""


class ProtocolTest(unittest.TestCase):
    def test_interruptions(self):
        sequences = []
        parallel = duplicates = 0
        with TemporaryDirectory() as work, chdir(work):
            git("init", "-q", "-b", BRANCH)
            git("config", "user.name", "Local test")
            git("config", "user.email", "local@example.invalid")
            git("config", "commit.gpgsign", "false")
            git("commit", "-qm", "baseline", "--allow-empty")
            ROOT.mkdir()
            journal = Journal()
            journal.plan("STEP", ["E04-2"], ["example"], [], "Check stale cache")
            for mode, status in [("after-append",71),("before-rename",72)]:
                journal.start("STEP")
                previous = (ROOT/"checkpoint.json").read_bytes()
                result = subprocess.run([sys.executable,"-c",CHILD,str(SCRIPT.parent),mode], timeout=15)
                self.assertEqual(result.returncode,status)
                self.assertEqual(previous, (ROOT/"checkpoint.json").read_bytes())
                journal = Journal()
                self.assertEqual(journal.tasks["STEP"]["state"],"VALIDATING")
                self.assertEqual(journal.seq, json.loads(previous)["sequence"]+1)
                journal.reconcile()
                journal = Journal()
                journal.reconcile()
                self.assertEqual(journal.tasks["STEP"]["state"],"REPAIR")
                self.assertEqual(json.loads((ROOT/"checkpoint.json").read_bytes())["sha256"],journal.prev)
                sequences.append(journal.seq)
                duplicates += len(journal.tasks)-1
            with (ROOT/"lock").open("a") as lock:
                fcntl.flock(lock,fcntl.LOCK_EX)
                process = subprocess.run([sys.executable,SCRIPT,"status"],capture_output=True,timeout=15)
                parallel += int(process.returncode == 0)
                self.assertIn(b"BlockingIOError",process.stderr)
            damaged = journal.path.read_bytes()[:-1]
            journal.path.write_bytes(damaged)
            rejected = False
            try:
                Journal()
            except ValueError:
                rejected = True
            forensic = any(p.read_bytes() == damaged for p in (ROOT/"runs").glob("corrupt-*"))
            self.assertEqual(journal.path.read_bytes(),damaged)
            self.assertTrue(rejected and forensic and parallel == duplicates == 0)
            print(json.dumps(dict(test="T-E04-2",observed=dict(parallelWriters=parallel,
                duplicateTasks=duplicates,truncationRejected=rejected,forensicCopy=forensic),
                details=dict(replayedSequences=sequences,cutPoints=["after-append","before-rename"])),sort_keys=True))


if __name__ == "__main__":
    unittest.main()
