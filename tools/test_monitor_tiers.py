import json
from pathlib import Path
import tempfile
import unittest

import monitor_tiers as monitor


class TierValidation(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.job = Path(t.name)
        (self.job/"plan.json").write_text(json.dumps(dict(tiers=monitor.endurance.TIERS,head="fixture")))

    def mark(self,name,done=True):
        run = self.job/name
        run.mkdir()
        if done:
            (run/"result.json").write_text("{}")

    def test_no_join(self):
        self.mark("3600-1",False)
        self.assertEqual(monitor.completed(self.job),([],3600))
        self.mark("3600-2")
        self.assertEqual(monitor.completed(self.job),([(3600,2)],14400))
        self.mark("14400-1",False)
        self.assertEqual(monitor.completed(self.job),([(3600,2)],14400))

    def test_reject_ambiguous_attempts(self):
        self.mark("3600-1")
        self.mark("3600-2")
        with self.assertRaisesRegex(ValueError,"conflicting"):
            monitor.completed(self.job)

    def test_skip(self):
        self.mark("14400-1")
        with self.assertRaisesRegex(ValueError,"order"):
            monitor.completed(self.job)

    def test_missing_first_attempt(self):
        self.mark("3600-2")
        with self.assertRaisesRegex(ValueError,"missing attempt"):
            monitor.completed(self.job)

    def test_false_complete(self):
        (self.job/"state.json").write_text('{"state":"complete"}')
        with self.assertRaisesRegex(ValueError,"premature"):
            monitor.review(self.job,self.job,{})

    def test_single_writer_and_stale_heartbeat(self):
        self.mark("3600-1",False)
        folder = self.job/"reviews"
        folder.mkdir()
        with (folder/"lock").open("a") as f:
            monitor.fcntl.flock(f,monitor.fcntl.LOCK_EX)
            with self.assertRaises(BlockingIOError):
                monitor.monitor(self.job,0)
        run = self.job/"3600-1"
        (run/"owner.json").write_text(json.dumps(dict(uid=monitor.os.getuid(),seconds=3600,
           plan=monitor.endurance.sha(self.job/"plan.json"))))
        (run/"heartbeat.jsonl").write_bytes(b'{"utc":10}\n{"utc":')
        with self.assertRaisesRegex(ValueError,"stale"):
            monitor.live(self.job,dict(run="3600-1"),60)


if __name__ == "__main__":
    unittest.main()
