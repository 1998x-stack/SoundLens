import copy
from pathlib import Path
import tempfile
import unittest

from tier_report import check_sequence
from state import encode


class Sequence(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.trace = Path(temp.name)/"trace"
        self.first = dict(exit=None,worker={"pid":42},db={"units":1},observedSeals=1,
                          native=dict(frames=16,sessionNS=10,awakeNS=10,sourceNS=8,queueHighWater=2))
        self.last = dict(exit=0,db={"units":2},observedSeals=2,
                         native=dict(frames=32,sessionNS=20,awakeNS=20,sourceNS=18,queueHighWater=3))

    def check(self, *rows):
        self.trace.write_bytes(b"".join(encode(row)+b"\n" for row in rows))
        check_sequence(self.trace,self.last,{"worker":42})

    def test_monotonic(self):
        self.check(self.first,self.last)
        for key in ["sessionNS","awakeNS","sourceNS","frames","queueHighWater"]:
            bad = copy.deepcopy(self.first)
            bad["native"][key] = 100
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.check(bad,self.last)

    def test_worker_and_terminal(self):
        with self.assertRaisesRegex(ValueError,"worker changed"):
            self.check(dict(self.first,worker={"pid":24}),self.last)
        with self.assertRaisesRegex(ValueError,"terminal mismatch"):
            self.check(self.first,dict(self.last,observedSeals=3))
        with self.assertRaisesRegex(ValueError,"terminal mismatch"):
            self.check(self.first)


if __name__ == "__main__":
    unittest.main()
