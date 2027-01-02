"""Bind a human-reviewed case to one committed run, without copying observed values by hand."""
import csv
import hashlib
import json
from pathlib import Path

from tools.audit import CATALOG, check_case, check_run, compare, parse_json
from tools.state import atomic, git, require


def hashes(commit, files):
    result = {}
    for name in files:
        data = Path(name).read_bytes()
        require(git("show", f"{commit}:{name}", raw=True) == data, f"untested edit {name}")
        result[name] = hashlib.sha256(data).hexdigest()
    require(result, "no files")
    return result


def bind(task, cases, environment, reviewer):
    """cases maps T-ID to (scope, code paths, runner paths). Empty paths reuse prior mapping."""
    index = Path(CATALOG, "results.json")
    results = parse_json(index.read_text())
    with Path(CATALOG, "cases.tsv").open() as stream:
        catalog = dict(check_case(c) for c in csv.DictReader(stream, delimiter="\t", quoting=csv.QUOTE_NONE))
    commit, = git("log", "--format=%H", "--grep=^Task-ID: " + task + "$").splitlines()
    name = f"evidence/{task}.json"
    digest = hashes(commit, [name])[name]
    require(git("show", "-s", "--format=%(trailers:key=Evidence-SHA256,valueonly)", commit) == digest,
            "evidence trailer mismatch")
    artifact = parse_json(Path(name).read_text())
    require(artifact["taskID"] == task and artifact["parent"] == git("rev-parse", commit + "^"),
            "wrong task or parent")
    pending = {}
    for test, (scope, code, runner) in cases.items():
        require(scope and reviewer and environment, "missing review")
        case = catalog[test]
        require(case["procedure"] and test in artifact["tests"], f"unplanned {test}")
        old = results.get(test, {})
        ((command, observed),) = [(r["command"], parse_json(line)["observed"])
                             for r in artifact["runs"] for line in r["output"].splitlines()
                             if line.startswith("{") and parse_json(line).get("test") == test]
        report = dict(status="PASS", test=test, caseSHA256=case["caseSHA256"], environment=environment,
                      reviewer=reviewer, scope=scope, command=command, artifact=name, artifactSHA256=digest,
                      commit=commit, testedTree=artifact["testedTree"], observed=observed)
        check_run(report, artifact)
        compare(case, report)
        path = f"{CATALOG}/reports/{test}.json"
        data = (json.dumps(report, indent=2, ensure_ascii=False) + "\n").encode()
        results[test] = dict(status="PASS", code=hashes(commit, code or old["code"]),
                             runner=hashes(commit, runner or old["runner"]),
                             evidence={path: hashlib.sha256(data).hexdigest()})
        pending[Path(path)] = data
    for path, data in pending.items():
        atomic(path, data)
    atomic(index, (json.dumps(results, indent=2, ensure_ascii=False) + "\n").encode())
