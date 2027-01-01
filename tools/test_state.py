"""Recovery tests run in disposable repositories with local-only remotes."""
from contextlib import chdir
import fcntl
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from tools.state import BRANCH, Journal, ROOT, git


class Recovery(TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.enterContext(chdir(directory.name))
        git("init", "-q", "-b", BRANCH)
        git("config", "user.name", "Fixture")
        git("config", "user.email", "fixture@example.invalid")
        git("config", "commit.gpgsign", "false")
        git("commit", "-qm", "fixture", "--allow-empty")
        ROOT.mkdir()
        self.j = Journal()
        self.j.plan("TEST", ["E04-2"], ["probe"], [], "run probe")
        self.j.start("TEST")
        Path("probe").write_text("ok\n")
        git("add", "probe")

    def test_commit_crash_replay_and_remote(self):
        self.j.validation("TEST", ["grep -q ok probe"])
        events = self.j.path.read_bytes()
        self.j.commit("TEST", "test fixture")
        self.assertEqual(self.j.tasks["TEST"]["state"], "DONE")
        self.j.path.write_bytes(events)  # crash directly after Git wrote the commit
        (ROOT/"checkpoint.json").unlink()
        restored = Journal()
        restored.reconcile()
        restored = Journal()
        restored.reconcile()
        self.assertEqual(restored.tasks["TEST"]["commit"], git("rev-parse", "HEAD"))
        self.assertEqual(git("rev-list", "--count", "HEAD"), "2")
        git("init", "-q", "--bare", ".state/remote")
        git("remote", "add", "origin", ".state/remote")
        restored.push("TEST")
        self.assertEqual(Journal().tasks["TEST"]["push"], "PASS")
        sha = restored.tasks["TEST"]["commit"]
        report = dict(commit=sha, trailer=git("show", "-s", "--format=%(trailers:key=Evidence-SHA256,valueonly)", sha),
                      sequence=restored.seq)
        Path("evidence/TEST.json").write_text("changed")
        with self.assertRaisesRegex(ValueError, "changed or missing"):
            Journal().reconcile()
        observed = dict(matchingCommits=len(git("log", "--format=%H", "--grep=^Task-ID: TEST$").splitlines()),
                        reconciled=sha == git("rev-parse", "HEAD"), corruptEvidenceAccepted=False)
        print(json.dumps(dict(test="T-E04-3", observed=observed, artifact=report), sort_keys=True))

    def test_reject_truncation_or_tampering(self):
        data = self.j.path.read_bytes()
        for broken in (data[:-1], data.replace(b'RUNNING', b'INVALID'), data.splitlines(True)[0]):
            self.j.path.write_bytes(broken)
            with self.assertRaises(ValueError):
                Journal()
            self.assertIn(broken, [p.read_bytes() for p in (ROOT/"runs").iterdir()])

    def test_interrupted_validation_and_ownership(self):
        self.j.record("TEST", "VALIDATING", commands=["false"])
        recovered = Journal()
        recovered.reconcile()
        self.assertEqual(recovered.tasks["TEST"]["state"], "REPAIR")
        recovered.start("TEST")
        Path("user").write_text("keep")
        git("add", "user")
        with self.assertRaisesRegex(ValueError, "foreign stage"):
            recovered.validation("TEST", ["true"])
        self.assertEqual(git("show", ":user"), "keep")

    def test_dependency_cancel_and_failure_bound(self):
        self.j.plan("NEXT", ["E04-3"], ["next"], ["TEST"], "next")
        with self.assertRaisesRegex(ValueError, "waiting"):
            self.j.start("NEXT")
        self.j.record("NEXT", "CANCELLED")
        for i in range(3):
            if i:
                self.j.start("TEST")
            with self.assertRaisesRegex(ValueError, "validation failed"):
                self.j.validation("TEST", ["false"])
        self.assertEqual(Journal().tasks["TEST"]["state"], "BLOCKED")
        self.assertEqual(json.loads((ROOT/"blockers.json").read_bytes())[0]["attempt"], 3)

    def test_lock(self):
        with (ROOT/"lock").open("a") as a, (ROOT/"lock").open("a") as b:
            fcntl.flock(a, fcntl.LOCK_EX)
            with self.assertRaises(BlockingIOError):
                fcntl.flock(b, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_interrupted_evidence_write(self):
        from unittest.mock import patch
        original_record = self.j.record
        def interrupt(key, state, **fields):
            if state == "VERIFIED":
                raise InterruptedError
            return original_record(key, state, **fields)
        with patch.object(self.j, "record", interrupt):
            with self.assertRaises(InterruptedError):
                self.j.validation("TEST", ["grep -q ok probe"])
        recovered = Journal()
        recovered.reconcile()
        recovered.start("TEST")
        recovered.validation("TEST", ["grep -q ok probe"])
        recovered.commit("TEST", "verified after interruption")
        self.assertEqual(git("rev-list", "--count", "HEAD"), "2")

    def test_restart_preserves_unstaged_changes(self):
        self.j.validation("TEST", ["grep -q ok probe"])
        Path("probe").write_text("user edit")
        restarted = Journal()
        restarted.reconcile()
        self.assertEqual(restarted.tasks["TEST"]["state"], "REPAIR")
        with self.assertRaises(ValueError):
            restarted.commit("TEST", "stale")
        self.assertEqual(Path("probe").read_text(), "user edit")

    def test_missing_command_and_invalid_plan(self):
        with self.assertRaisesRegex(ValueError, "unknown dependency"):
            self.j.plan("OTHER", ["E04-3"], ["other"], ["UNKNOWN"], "probe")
        with self.assertRaisesRegex(ValueError, "validation failed"):
            self.j.validation("TEST", ["./nonexistent"])
        self.assertEqual(Journal().tasks["TEST"]["state"], "REPAIR")

    def test_process_exit_during_checkpoint(self):
        import subprocess
        import sys
        script = """
import os, sys
sys.path.insert(0,sys.argv[1])
from tools.state import Journal
j = Journal()
j.save = lambda: os._exit(23)
j.record('TEST','VALIDATING',commands=['true'])
"""
        result = subprocess.run([sys.executable, "-c", script, str(Path(__file__).resolve().parents[1])])
        self.assertEqual(result.returncode, 23)
        restarted = Journal()
        self.assertEqual(restarted.tasks["TEST"]["state"], "VALIDATING")
        restarted.reconcile()
        self.assertEqual(restarted.tasks["TEST"]["state"], "REPAIR")
