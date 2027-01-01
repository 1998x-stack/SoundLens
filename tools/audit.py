#!/usr/bin/env python3
"""Validate the SoundLens traceability baseline and check acceptance observations."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BASE = "3ff8cdbbbc7b68b0c02c92e088dc44a9db8ee970"
TRACE = "docs/specifications/13_TRACEABILITY_MATRIX.md"
CATALOG = "docs/acceptance"
PHASES = [f"P{i}" for i in range(8)]
GATES = {f"G{i:02}" for i in range(1, 13)}
RESOLUTIONS = {f"C{i:02}" for i in range(1, 16)}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def unique(pairs):
    index = {}
    for key, value in pairs:
        check(key not in index, f"duplicate {key}")
        index[key] = value
    return index


def parse_json(text):
    return json.loads(text, object_pairs_hook=unique)


def local_file(root, name):
    path = (root / name).resolve()
    check(path.is_relative_to(root) and path.is_file(), f"invalid path {name}")
    return path


def rows(text):
    return [[cell.strip() for cell in line.strip("|").split("|")]
            for line in text.splitlines() if line.startswith("| ")]


def baseline():
    result = subprocess.run(["git", "show", f"{BASE}:{TRACE}"], cwd=ROOT,
                            capture_output=True, text=True, check=True)
    return result.stdout


def check_sources(root, original):
    docs = root / "docs"
    adrs = unique((p.name[:3], p) for p in sorted(docs.glob("*/[A-Z][0-9][0-9]-*.md")))
    specs = unique((p.name[:2], p) for p in sorted((docs / "specifications").glob("*.md")))
    check(len(adrs) == 32, "expected 32 ADRs")
    check(set(specs) == {f"{n:02}" for n in range(16)}, "expected specs 00–15")
    recovered = 0
    for adr, path in adrs.items():
        body = path.read_text()
        recovered += "reconstructed" in body.lower()
        check(body.startswith(f"# {adr} ") and "Status: Accepted" in body, f"invalid ADR {adr}")

    matrix = rows((root / TRACE).read_text())
    check(matrix == rows(original.split("## Test catalog")[0]), "baseline mapping or status drift")
    mapping = unique((r[0], r[2].split(",")) for r in matrix if r[0] in adrs)
    check(set(mapping) == set(adrs), "orphan ADR")
    for adr, numbers in mapping.items():
        check(set(numbers) <= specs.keys(), f"unknown spec in {adr}")
    requirements = unique((r[0], r) for r in matrix if r[0].startswith("R-"))
    check(len(requirements) == 92, "expected 92 requirements")
    tests = unique((r[4], r[0]) for r in requirements.values())
    check({r[1] for r in requirements.values()} == set(adrs), "missing ADR requirement")
    for req, adr, label, spec, test, _ in requirements.values():
        check(req == "R-" + test[2:] and req.split("-")[1] == adr and
              spec in mapping[adr] and label, f"invalid requirement mapping {req}")

    links = 0
    commits = set()
    known = adrs.keys() | GATES | RESOLUTIONS | {"P95"}
    for path in [root / "AGENTS.md", *adrs.values(), *specs.values()]:
        text = path.read_text()
        commits.update(re.findall(r"\b[0-9a-f]{40}\b", text))
        for target in re.findall(r"\]\(([^)]+)\)", text):
            file, _, fragment = target.partition("#")
            linked = local_file(root, path.parent / (file or path.name))
            if fragment:
                headings = re.findall(r"^#+ (.*)$", linked.read_text(), re.M)
                check(fragment in {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-")
                                   for h in headings}, f"broken heading {target}")
            links += 1
        if path == specs["00"]:
            check(sorted(re.findall(r"\]\(([^)]+)\)", text)) == sorted(p.name for p in specs.values()),
                  "incomplete master index")
        for ref in re.findall(r"\b[A-Z]\d{2}\b", text):
            check(ref in known, f"{path.name} unknown reference {ref}")
        for ref in re.findall(r"\b[RT]-[A-Z]\d+-\d+\b", text):
            check(ref in tests or ref in requirements, f"{path.name} unknown ID {ref}")
    for sha in sorted(commits):
        commit = subprocess.run(["git", "cat-file", "-t", sha], cwd=ROOT, capture_output=True, text=True)
        check(commit.stdout.strip() == "commit", f"unknown commit reference {sha}")

    dag = specs["11"].read_text().split("## Task DAG\n", 1)[-1].split(".", 1)[0]
    check([s.strip().split(" ", 1)[0] for s in dag.split("→")] == PHASES, "roadmap dependency drift")
    for number, prefix, required in (("12", "G", GATES), ("15", "C", RESOLUTIONS)):
        for part in specs[number].read_text().split("\n\n")[:2 if number == "12" else 1]:
            ids = re.findall(rf"\b{prefix}\d\d\b", part)
            check(len(ids) == len(required) and set(ids) == required, f"{prefix} inventory drift")

    records = {}
    for test, req in tests.items():
        _, adr, label, spec, _, _ = requirements[req]
        records[test] = dict(requirement=req, constraint=label, adr=str(adrs[adr].relative_to(root)),
                             spec=str(specs[spec].relative_to(root)))
    return records, links, recovered, len(commits)


def check_case(case):
    test = case["test"]
    check(None not in case and None not in case.values(), f"{test} malformed case")
    for key in ("fixture", "procedure", "artifact"):
        value = case[key].strip()
        check(len(value) >= 8 and not re.search("configure relevant fixture|requirement holds|TBD|TODO",
                                                value, re.I), f"{test} generic {key}")
    case["expected"] = parse_json(case["expected"])
    check(isinstance(case["expected"], dict) and len(case["expected"]) >= 2,
          f"{test} missing assertions")
    for expected in case["expected"].values():
        if isinstance(expected, dict):
            check(set(expected) == {"max"} and type(expected["max"]) in (float, int),
                  f"{test} invalid bound")
    case["caseSHA256"] = hashlib.sha256(json.dumps(case, sort_keys=True).encode()).hexdigest()
    return test, case


def compare(case, report):
    """Evaluate typed observations. This does not attest to how they were collected."""
    test = case["test"]
    check(report["test"] == test, f"{test} evidence test mismatch")
    observed = report["observed"]
    check(isinstance(observed, dict), f"{test} invalid observations")
    for field, expected in case["expected"].items():
        check(field in observed, f"{test} missing observation {field}")
        value = observed[field]
        if isinstance(expected, dict):
            match = type(value) in (float, int) and 0 <= value <= expected["max"]
        else:
            match = json.dumps(value) == json.dumps(expected)
        check(match, f"{test} mismatch {field}")


def check_run(report, artifact):
    """Compare the reviewed measurements with their exact successful command."""
    test = report["test"]
    runs = [r for r in artifact["runs"] if r["command"] == report["command"]]
    check(len(runs) == 1 and runs[0]["exitCode"] == 0, f"{test} no unique successful run")
    observed = []
    for line in runs[0]["output"].splitlines():
        if line.startswith("{"):
            record = parse_json(line)
            if isinstance(record, dict) and record.get("test") == test:
                observed.append(record["observed"])
    check(json.dumps(observed, sort_keys=True) == json.dumps([report["observed"]], sort_keys=True),
          f"{test} observations disagree with run")


def check_result(root, case, result):
    test = case["test"]
    status = result["status"]
    check(result.keys() <= {"status", "code", "runner", "evidence", "reason", "exclusion"},
          f"{test} unknown result field")
    check(status in {"PASS", "FAIL", "BLOCKED", "NOT RUN", "NOT APPLICABLE"},
          f"{test} invalid status")
    if status in {"BLOCKED", "FAIL", "NOT APPLICABLE"}:
        reason = result.get("reason")
        check(isinstance(reason, str) and reason.strip(), f"{test} missing reason")
    if status == "NOT APPLICABLE":
        check(test in {"T-S05-2", "T-S05-3", "T-S01-2"} and result.get("exclusion"),
              f"{test} core or unapproved exclusion")
    for key in ("code", "runner", "evidence"):
        files = result.get(key, {})
        check(isinstance(files, dict), f"{test} invalid {key}")
        if status in {"PASS", "FAIL"}:
            check(files, f"{test} missing {key}")
        for name, digest in files.items():
            check(not Path(name).is_absolute() and ".." not in Path(name).parts,
                  f"{test} invalid path {name}")
            path = local_file(root, name)
            check(hashlib.sha256(path.read_bytes()).hexdigest() == digest, f"{test} stale {name}")
            if key == "evidence":
                report = parse_json(path.read_text())
                check(isinstance(report, dict), f"{test} invalid evidence")
                for field in ("command", "environment", "reviewer", "artifact"):
                    check(isinstance(report.get(field), str) and report[field].strip(),
                          f"{test} missing {field}")
                check(report.get("caseSHA256") == case["caseSHA256"], f"{test} stale procedure")
                check(re.fullmatch("[0-9a-f]{64}", report.get("artifactSHA256", "")),
                      f"{test} missing artifact hash")
                source = Path(report["artifact"])
                check(not source.is_absolute() and ".." not in source.parts, f"{test} invalid artifact")
                raw = local_file(root, source)
                check(hashlib.sha256(raw.read_bytes()).hexdigest() == report["artifactSHA256"],
                      f"{test} stale artifact")
                check(report["test"] == test and report["status"] == status, f"{test} report mismatch")
                if status == "PASS":
                    check_run(report, parse_json(raw.read_text()))
                    compare(case, report)


def audit(root=ROOT, release=False):
    original = baseline()
    records, links, recovered, commits = check_sources(root, original)
    with (root / CATALOG / "cases.tsv").open(newline="") as stream:
        reader = csv.DictReader(stream, delimiter="\t", quoting=csv.QUOTE_NONE)
        check(reader.fieldnames == ["test", "fixture", "procedure", "expected", "artifact"],
              "invalid catalog header")
        cases = unique(check_case(c) for c in reader)
    check(cases.keys() == records.keys(), "missing or orphan case")
    check(len({c["procedure"] for c in cases.values()}) == len(cases), "duplicate procedure")
    results = parse_json((root / CATALOG / "results.json").read_text())
    check(isinstance(results, dict) and results.keys() <= cases.keys(), "orphan result")
    counts = {}
    for test, row in records.items():
        result = {"status": "NOT RUN", "code": {}, "runner": {}, "evidence": {}}
        if test in results:
            check(isinstance(results[test], dict) and "status" in results[test],
                  f"{test} missing status")
            result.update(results[test])
        check_result(root, cases[test], result)
        row.update(cases[test], result=result)
        status = result["status"]
        counts[status] = counts.get(status, 0) + 1
    # Preflight results are scoped observations, separate from acceptance decisions.
    for path in sorted((root / "evidence").glob("P0-*.json")):
        probe = parse_json(path.read_text())
        check(probe["taskID"] == path.stem, "misnamed preflight evidence")
        for test, req in zip(probe["tests"], probe["requirements"], strict=True):
            check(records[test]["requirement"] == req, f"mismatched preflight ID {test}")
            records[test].setdefault("preflight", []).append({
                "path": str(path.relative_to(root)), "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                "commands": [run["command"] for run in probe["runs"]]})
    if release:
        check(counts.keys() <= {"PASS", "NOT APPLICABLE"}, f"G11 incomplete {counts}")
    return dict(baseline=BASE, adrs=32, recoveredSummaries=recovered, specifications=16,
                links=links, commitReferences=commits, phases=PHASES,
                releaseGates=sorted(GATES), resolutions=len(RESOLUTIONS),
                requirements=len(records), cases=len(cases),
                genericCasesReplaced=original.count("Configure relevant fixture"),
                acceptance=counts, matrix=records)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--matrix", action="store_true", help="include joined case records")
    parser.add_argument("--release", action="store_true", help="fail on incomplete G11 links")
    parser.add_argument("--check", type=Path, help="compare observations without recording a result")
    args = parser.parse_args()
    report = audit(release=args.release)
    if args.check:
        observed = parse_json(args.check.read_text())
        compare(report["matrix"][observed["test"]], observed)
        report["matchedObservations"] = observed["test"]
    if not args.matrix:
        del report["matrix"]
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, TypeError, KeyError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Audit failed: {error}")
