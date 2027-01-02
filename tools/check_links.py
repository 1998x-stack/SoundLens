"""Join the current case index to the Git commit, original tested tree and exact source bytes."""
import hashlib
import json
import subprocess
from functools import lru_cache
from pathlib import Path

from tools.audit import audit, parse_json, check, ROOT


def git(*args, input=None):
    return subprocess.check_output(["git", *args],cwd=ROOT,input=input)


def tree_without_receipt(commit, parent, path):
    """Reconstruct a pre-evidence tree even on a clone without dangling tree objects."""
    # Task receipts are immutable. The verified commit must add exactly
    # its own receipt in evidence/, leaving the previous ones untouched.
    delta = git("diff","--name-status","--no-renames",parent,commit,"--","evidence").decode().splitlines()
    check(delta == ["A\t"+path], "unexpected receipt changes")
    before = git("ls-tree",parent,"--","evidence")
    current = git("ls-tree",commit)
    new = git("ls-tree",commit,"--","evidence")
    check(new and current.count(new)==1,"missing receipts directory")
    return git("mktree",input=current.replace(new,before)).decode().strip()


@lru_cache(maxsize=None)
def committed_hash(commit,name):
    return hashlib.sha256(git("show",commit+":"+name)).hexdigest()


def verify_case(test, result, history):
    check(len(result["evidence"])==1, f"{test} expected one reviewed report")
    path,=result["evidence"]
    report=parse_json((ROOT/path).read_text())
    artifact=report["artifact"]
    task=Path(artifact).stem
    check(task in history and artifact==f"evidence/{task}.json",f"{test} missing task history")
    sha,parent,trailer=history[task]
    raw=parse_json((ROOT/artifact).read_text())
    check(report.get("commit",sha)==sha and raw["parent"]==parent and raw["taskID"]==task,
          f"{test} commit mismatch")
    check(report["artifactSHA256"]==trailer==committed_hash(sha,artifact), f"{test} trailer mismatch")
    check(report.get("testedTree",raw["testedTree"])==raw["testedTree"]==reconstruct(sha,parent,artifact),
          f"{test} tested tree mismatch")
    check(test in raw["tests"] and "R-"+test[2:] in raw["requirements"],f"{test} unplanned test")
    for group in ("code","runner"):
        for name,expected in result[group].items():
            check(committed_hash(sha,name)==expected, f"{test} {group} mismatch at test commit")
    return sha


reconstruct=lru_cache(maxsize=None)(tree_without_receipt)


def main():
    report=audit()
    entries=git("log","--format=%H%x09%P%x09%(trailers:key=Task-ID,valueonly,unfold,separator=%x2C)"
                "%x09%(trailers:key=Evidence-SHA256,valueonly,unfold,separator=%x2C)").decode()
    history={}
    for line in entries.splitlines():
        sha,parent,task,trailer=line.split("\t")
        if task or trailer:
            check(task and task not in history and len(parent)==40, "invalid task or ancestry")
            history[task]=(sha,parent,trailer)
    links={test:verify_case(test,row["result"],history) for test,row in report["matrix"].items()
           if row["result"]["status"]=="PASS"}
    print(json.dumps(dict(verified=len(links),commits=len(set(links.values())),cases=links),sort_keys=True))


if __name__=="__main__":
    main()
