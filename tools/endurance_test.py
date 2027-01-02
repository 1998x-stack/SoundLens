"""Fault checks for the local file replay supervisor. No microphone, signing or TCC."""
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import unittest

import endurance as e


class SupervisorTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.job = Path(root.name).resolve()
        self.plan = {'tiers': [3600, 14400]}
        e.atomic(self.job/'plan.json', e.encode(self.plan))

    def test_inherited_lock_survives_supervisor_death(self):
        with e.exclusive(self.job) as lock:
            child = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(10)'],
                                     pass_fds=(lock.fileno(),))
        try:
            with self.assertRaisesRegex(ValueError, 'already active'):
                e.exclusive(self.job)
        finally:
            child.terminate()
            child.wait(timeout=5)
        with e.exclusive(self.job):
            self.assertEqual(e.next_tier(self.job, self.plan), (3600,1))

    def test_unexpected_exit_preserves_attempt(self):
        binary = self.job/'Evaluate'
        binary.write_text('#!/bin/sh\nkill -KILL $$\n')
        binary.chmod(0o700)
        first = self.job/'3600-1'
        first.mkdir()
        with e.exclusive(self.job) as lock:
            with self.assertRaisesRegex(ValueError, 'incomplete worker'):
                e.monitor(self.job, first, 3600, lock)
        data = (first/'heartbeat.jsonl').read_text().splitlines()
        self.assertEqual(e.json.loads(data[-1])['exit'], -signal.SIGKILL)
        self.assertEqual(e.next_tier(self.job, self.plan), (3600,2))
        (self.job/'3600-2').mkdir()
        with self.assertRaisesRegex(ValueError, 'attempt limit'):
            e.next_tier(self.job, self.plan)

    def test_invalid_telemetry(self):
        sample = {'db': {'gaps':0, 'units':719, 'indexed':719, 'durationNS':3600*10**9, 'minutes':60,
                         'latestFinalNS':3598*10**9, 'integrity':'sqlite+fk+fts5'},
                  'native': {'idle':1, 'frames':3600*16000, 'sessionNS':3601*10**9, 'sourceNS':3600*10**9,
                             'awakeNS':3601*10**9, 'queueDepth':3, 'queueHighWater':128, 'droppedBuffers':0},
                  'observedSeals':359, 'audioFolders':0, 'freeBytes':4 << 30, 'uptime':3601, 'exit':0}
        e.validate(sample,3600)
        for section, values in [
            (sample, {'observedSeals':358, 'audioFolders':1, 'freeBytes': 1 << 30, 'uptime':3599, 'exit':1}),
            (sample['db'], {'gaps':1, 'minutes':59, 'indexed':718, 'latestFinalNS':3000*10**9}),
            (sample['native'], {'frames':57599999, 'droppedBuffers':1, 'queueHighWater':129,
                                'idle':0, 'sessionNS':3599*10**9, 'awakeNS':3500*10**9})]:
            for key, bad in values.items():
                with self.subTest(key=key):
                    original = section[key]
                    section[key] = bad
                    with self.assertRaises(ValueError):
                        e.validate(sample,3600)
                    section[key] = original

    def test_no_summing_or_mutation(self):
        run = self.job/'3600-1'
        run.mkdir()
        (run/'heartbeat.jsonl').write_bytes(b'{}\n')
        record = {'planSHA256':e.sha(self.job/'plan.json'),
                  'heartbeatSHA256':e.sha(run/'heartbeat.jsonl'),
                  'db':{}, 'freeBytes':4 << 30, 'uptime':1800, 'exit':0}
        e.atomic(run/'result.json', e.encode(record))
        with self.assertRaisesRegex(ValueError, 'incomplete worker'):
            e.next_tier(self.job,self.plan)
        (run/'heartbeat.jsonl').write_bytes(b'')
        with self.assertRaisesRegex(ValueError, 'damaged previous tier'):
            e.next_tier(self.job,self.plan)

    def test_reject_gapped_heartbeat(self):
        data = self.job / 'heartbeat.jsonl'
        row = dict(exit=None, freeBytes=4 << 30, db={'walBytes':0}, uptime=0.01)
        data.write_bytes(e.encode(row)+b'\n'+e.encode(dict(row,uptime=50))+b'\n')
        with self.assertRaisesRegex(ValueError, 'disconnected'):
            e.summarize(data, 3600)
        data.write_bytes(e.encode(row)+b'\n')
        with self.assertRaisesRegex(ValueError, 'missing terminal'):
            e.summarize(data, 3600)

    def test_reject_changed_clip(self):
        for name in e.PINNED:
            (self.job/name).write_bytes(b'pinned')
        self.plan.update(sha256={name:e.sha(self.job/name) for name in e.PINNED})
        (self.job/'clip.flac').write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'pinned input changed'):
            e.check(self.job,self.plan)


if __name__ == '__main__':
    unittest.main(verbosity=2)
