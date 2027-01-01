"""Mutation tests on copies. No acceptance result is written to the repository."""
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import unittest

from tools.audit import CATALOG, ROOT, TRACE, audit, check_run, compare


class AuditTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        shutil.copytree(ROOT / "docs", self.root / "docs")
        shutil.copyfile(ROOT / "AGENTS.md", self.root / "AGENTS.md")
        self.cases = self.root / CATALOG / "cases.tsv"
        self.results = self.root / CATALOG / "results.json"
        self.results.write_text("{}")

    def test_baseline_and_release(self):
        report = audit(self.root)
        self.assertEqual(report["acceptance"], {"NOT RUN": 92})
        self.assertEqual(report["recoveredSummaries"], 17)
        self.assertEqual(len(report["matrix"]), 92)
        with self.assertRaisesRegex(ValueError, "G11 incomplete"):
            audit(self.root, release=True)

    def test_baseline_drift(self):
        path = self.root / TRACE
        text = path.read_text()
        for old, new in (("R-P01-1", "R-P01-2"), ("T-P01-1", "T-U01-1"), ("NOT RUN", "PASS")):
            path.write_text(text.replace(old, new, 1))
            with self.assertRaisesRegex(ValueError, "baseline mapping"):
                audit(self.root)

    def test_missing_duplicate_or_generic_case(self):
        lines = self.cases.read_text().splitlines(keepends=True)
        for bad, reason in ((lines[:-1], "missing"), (lines + lines[1:2], "duplicate"),
                            ([line.replace("Start capture", "Configure relevant fixture")
                              for line in lines], "generic")):
            self.cases.write_text("".join(bad))
            with self.assertRaisesRegex(ValueError, reason):
                audit(self.root)

    def test_dangling_references_and_dependency_cycles(self):
        for number, old, new, reason in [
            ("00", "01_PRODUCT_REQUIREMENTS.md", "missing.md", "invalid path"),
            ("00", "b935df48", "00000000", "unknown commit reference"),
            ("01", "P01–P06", "P01–P98", "unknown reference"),
            ("11", "→ P2 ASR", "→ P0 ASR", "roadmap"),
            ("12", "G12", "G08", "inventory"),
        ]:
            path = next((self.root / "docs/specifications").glob(number + "_*"))
            text = path.read_text()
            path.write_text(text.replace(old, new, 1))
            with self.assertRaisesRegex(ValueError, reason):
                audit(self.root)
            path.write_text(text)

    def test_refuse_unsupported_claims(self):
        for text in ('{"T-P01-1":{"status":"PASS"}}',
                     '{"T-P01-1":{"status":"NOT APPLICABLE","reason":"core"}}',
                     '{"T-X99-1":{"status":"BLOCKED"}}',
                     '{"T-P01-1":{}, "T-P01-1":{}}',
                     '{"T-P01-1":{"status":"NOT RUN","code":{"../secret":""}}}'):
            self.results.write_text(text)
            with self.assertRaises(ValueError):
                audit(self.root)

    def test_typed_and_bounded_observations(self):
        matrix = audit(self.root)["matrix"]
        case = matrix["T-E04-4"]
        observed = dict(actualPeak=3, overlappingWrites=0, fourthRejected=True)
        report = dict(test=case["test"], observed=observed)
        compare(case, report)
        for change in [dict(actualPeak=4), dict(actualPeak=-1), dict(actualPeak=True),
                       dict(fourthRejected=1), dict(overlappingWrites=False)]:
            with self.assertRaisesRegex(ValueError, "mismatch"):
                compare(case, dict(report, observed={**observed, **change}))

    def test_all_assertions_detect_mutations(self):
        for test, case in audit(self.root)["matrix"].items():
            fields = {k: v["max"] if isinstance(v, dict) else v
                      for k, v in case["expected"].items()}
            compare(case, dict(test=test, observed=fields))
            for missing in fields:
                with self.subTest(test=test, field=missing), self.assertRaises(ValueError):
                    observed = {k: v for k, v in fields.items() if k != missing}
                    compare(case, dict(test=test, observed=observed))

    def test_report_must_match_actual_run(self):
        report = dict(test="T-D01-1", command="run", observed={"fkRejected": True})
        row = json.dumps(report)
        run = dict(output=row, command="run", exitCode=0)
        check_run(report, dict(runs=[run]))
        for bad in [[], [run, run], [dict(run, exitCode=1)], [dict(run, command="other")],
                    [dict(run, output=row.replace("true", "1"))], [dict(run, output="")],
                    [dict(run, output=row+"\n"+row)]]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                check_run(report, dict(runs=bad))

    def test_stale_evidence_paths_and_case(self):
        test = "T-P01-1"
        case = audit(self.root)["matrix"][test]

        def fixture(name, text):
            (self.root / name).write_text(text)
            return {name: hashlib.sha256(text.encode()).hexdigest()}

        output = json.dumps(dict(test=test, observed=case["expected"]))
        artifact = fixture("fixture", json.dumps(dict(runs=[
            dict(output=output, command="fixture", exitCode=0)])))
        report = dict(test=test, observed=case["expected"], status="PASS", command="fixture",
                      artifact="fixture", environment="test", reviewer="test",
                      artifactSHA256=artifact["fixture"],
                      caseSHA256=case["caseSHA256"])
        result = dict(status="PASS", code=fixture("source", "source"),
                      runner=fixture("runner", "runner"),
                      evidence=fixture("report", json.dumps(report)))
        self.results.write_text(json.dumps({test: result}))
        self.assertEqual(audit(self.root)["acceptance"]["PASS"], 1)
        for name in ("source", "runner", "report", "fixture"):
            path = self.root / name
            content = path.read_text()
            path.write_text(content + "!")
            with self.assertRaisesRegex(ValueError, "stale"):
                audit(self.root)
            path.write_text(content)
        self.cases.write_text(self.cases.read_text().replace("60 s lecture", "90 s lecture"))
        with self.assertRaisesRegex(ValueError, "stale procedure"):
            audit(self.root)


if __name__ == "__main__":
    unittest.main()
