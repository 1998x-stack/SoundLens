"""Offline deterministic regression tests with no corpus dependency."""
from collections import Counter
import itertools
import json
import random
import tempfile
import unittest
from pathlib import Path

from score import errors, evaluate, measure, paired, read_outputs, tokens


class MetricsTests(unittest.TestCase):
    def test_normalization(self):
        self.assertEqual(tokens("ＯＮＥ，研究 can't 3.14mg。"),
                         ["one", "研", "究", "can't", "3.14", "mg"])
        self.assertEqual(tokens("No, GIANT。"), ["no", "giant"])

    def test_errors(self):
        self.assertEqual(errors("abc", "abxz"), Counter(units=3, substitutions=1, insertions=1))
        self.assertEqual(errors("abcd", ""), Counter(units=4, deletions=4))
        self.assertEqual(errors("", "abc"), Counter(insertions=3))

    def test_edit_invariants(self):
        rng = random.Random(42)
        samples = ["".join(rng.choices("abcd", k=n)) for n in range(12)]
        for a, b in itertools.product(samples, repeat=2):
            counts = errors(a, b)
            self.assertEqual(len(a) + counts["insertions"] - counts["deletions"], len(b))
            self.assertEqual(counts.total() - len(a), errors(b, a).total() - len(b))

    def test_failure_coverage_and_group_weight(self):
        rows = [dict(id=str(i), session=str(i), locale="en-US", reference=text, duration=1)
                for i, text in enumerate(("one two three", "four"))]
        outputs = {"0": {"text": "one two three"}, "1": {"error": True}}
        groups, stats = evaluate(rows, outputs)
        self.assertEqual(stats["metrics"]["WER"]["micro"], 0.25)
        self.assertEqual(stats["metrics"]["WER"]["macro"], 0.5)
        self.assertEqual(stats["extras"]["failures"], 1)
        self.assertEqual(paired(groups["WER"], groups["WER"])["interval95"], [0, 0])

    def test_terms_digits_and_timing(self):
        row = dict(locale="zh-CN", reference="科学研究 15 mg", duration=2)
        counts = measure(row, dict(text="研究 50 mg", start=0.1, end=2.1))
        self.assertEqual(counts["extras"]["outOfClip"], 1)
        self.assertEqual(counts["extras"]["termsMatched"], 1)
        self.assertEqual(counts["extras"]["numbersAdded"], 1)
        self.assertEqual(counts["extras"]["numbersMatched"], 0)
        self.assertEqual(counts["CER"]["substitutions"], 2)
        with self.assertRaises(ValueError):
            measure(row, dict(text="15", start=float("nan"), end=2))

    def test_missing_duplicate_and_empty_hypotheses(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "hypotheses"
            for items in ([], [{"id": "z", "text": "ok"}], [{"id": "a", "text": "ok"}] * 2,
                          [{"id": "a", "text": ""}], [{"id": "a", "error": 1}]):
                path.write_text("\n".join(map(json.dumps, items)))
                with self.assertRaises(ValueError):
                    read_outputs([{"id": "a"}], path)


if __name__ == "__main__":
    unittest.main()
