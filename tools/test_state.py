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
        self.assertEqual(restored.tasks["TEST"]["commit"], git("rev-parse", "HEAD"))
        self.assertEqual(git("rev-list", "--count", "HEAD"), "2")
        git("init", "-q", "--bare", ".state/remote")
        git("remote", "add", "origin", ".state/remote")
        restored.push("TEST")
        self.assertEqual(Journal().tasks["TEST"]["push"], "PASS")
        Path("evidence/TEST.json").write_text("changed")
        with self.assertRaisesRegex(ValueError, "changed or missing"):
            Journal().reconcile()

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
