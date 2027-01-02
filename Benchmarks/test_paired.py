import unittest

from corpus import digest
from paired import STAGES, delta, summary, validate


class Paired(unittest.TestCase):
    def setUp(self):
        self.clip = dict(reference="TEST", duration=1)
        self.row = dict(timestamps={k: i for i, k in enumerate(STAGES + ["final","persisted","finished"])},
                        counters=dict(droppedBuffers=0, frames=16000, queueDepth=0, queueHighWater=128),
                        poll=1, gaps=0, wordsSHA256=digest(b"test"), peakBytes=1, cpu=1, energyNJ=1)

    def test_occlusion_does_not_imply_visibility(self):
        trial = validate(self.row, self.clip)
        self.assertNotIn("visible", trial)
        self.assertNotIn("visible", summary([trial, dict(trial, visible=20)]))

    def test_missing_frame_word_change_gap_rejected(self):
        for row in [dict(self.row, gaps=1), dict(self.row, wordsSHA256=digest(b"another")),
                    dict(self.row, counters=dict(self.row["counters"], frames=15999))]:
            with self.assertRaises(ValueError):
                validate(row, self.clip)

    def test_nonmonotonic_or_missing_stage(self):
        self.row["timestamps"]["main"] = 1
        with self.assertRaises(ValueError):
            validate(self.row, self.clip)
        del self.row["timestamps"]["main"]
        with self.assertRaises(KeyError):
            validate(self.row, self.clip)

    def test_nearest_rank_and_paired_bootstrap(self):
        self.assertEqual(summary([dict(cpu=i) for i in range(1, 101)])["cpu"], [50, 95, 99])
        self.assertEqual(delta([4, 2, 3], [2, 0, 1]), [-2, -2, -2])
        with self.assertRaises(ValueError):
            delta([1], [1, 2])


if __name__ == "__main__":
    unittest.main()
