"""Validate completed file tiers locally without interrupting the active worker.

No capture, job submission, restart, journal mutation or Git writes. Waiting
is bounded and fails on worker loss. A retry is always a distinct attempt.
"""
import argparse
import fcntl
import json
import os
from pathlib import Path
import time

import endurance
from state import atomic, encode, require
from tier_report import reconcile


def completed(job):
    """Only consecutive, unambiguous tier receipts can enter the reviewed set."""
    results = []
    pending = None
    for seconds in endurance.TIERS:
        attempts = [i for i in (1,2) if (job/f"{seconds}-{i}").is_dir()]
        done = [i for i in attempts if (job/f"{seconds}-{i}/result.json").is_file()]
        require(not attempts or attempts == list(range(1, max(attempts)+1)), "missing attempt")
        require(len(done) <= 1 and (not done or done[-1] == attempts[-1]), "conflicting results")
        if pending is not None:
            require(not attempts, "tier order violation")
        elif not done:
            pending = seconds
        else:
            results.append((seconds, done[0]))
    return results, pending


def live(job, state, now):
    name = state["run"]
    require(name in {f"{n}-{i}" for n in endurance.TIERS for i in (1,2)}, "unknown tier")
    run = job/name
    owner = endurance.read(run/"owner.json")
    require(owner["plan"] == endurance.sha(job/"plan.json") and owner["uid"] == os.getuid()
            and owner["seconds"] == int(name.split("-")[0]), "unverified owner")
    path = run/"heartbeat.jsonl"
    with path.open("rb") as stream:
        stream.seek(max(0,stream.seek(0,2)-32768))
        lines = stream.read().splitlines(keepends=True)
    # A concurrent append may still be in progress.
    row = json.loads(next(line for line in reversed(lines) if line.endswith(b"\n")))
    require(0 <= now-row["utc"] < 45, "stale heartbeat")
    if row["exit"] is None:
        require(row["worker"]["pid"] == owner["worker"] and
                "worker" in endurance.processes(owner["worker"], owner["supervisor"]),
                "worker ownership changed")
    endurance.validate(row,owner["seconds"])
    return dict(attempt=name, uptime=row["uptime"],frames=row.get("native",{}).get("frames"),
                finals=row["db"].get("units"),gaps=row["db"].get("gaps"),terminalSample=row["exit"])


def review(job, folder, prior):
    plan = endurance.read(job/"plan.json")
    require(plan["tiers"] == endurance.TIERS, "unexpected plan")
    state = endurance.read(job/"state.json")
    receipts, pending = completed(job)
    require(state["state"] in {"running","complete","failed"}, "job has not started")
    require(state["state"] != "complete" or pending is None, "premature completion")
    verified = {}
    for n,i in receipts:
        key = f"{n}-{i}"
        record = job/key/"result.json"
        if key not in prior:
            result = reconcile(job,n,i)
            path = folder/f"{key}.json"
            data = encode(result)
            if path.exists():
                require(path.read_bytes() == data, "stored review mismatch")
            else:
                atomic(path,data)
            prior[key] = result["resultSHA256"]
        require(prior[key] == endurance.sha(record), "receipt changed")
        verified[key] = prior[key]
    require(verified == prior, "previously verified tier disappeared")
    out = dict(state=state["state"],head=plan["head"],verified=verified,pendingSeconds=pending)
    if state["state"] == "running":
        out["live"] = live(job,state,time.time())
    elif state["state"] == "failed":
        out["failedAttempt"] = state["run"]
        out["fingerprint"] = state.get("fingerprint")
    require(state == endurance.read(job/"state.json"), "tier transition in progress")
    return out


def monitor(job, wait):
    require(job.is_dir() and not job.is_symlink(), "missing job")
    folder = job/"reviews"
    folder.mkdir(exist_ok=True)
    prior = {}
    deadline = time.monotonic()+wait
    with (folder/"lock").open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        while True:
            for retry in range(3):
                try:
                    report = review(job,folder,prior)
                    break
                except (OSError,ValueError,StopIteration):
                    if retry == 2:
                        raise
                    time.sleep(2)
            atomic(folder/"progress.json",encode(dict(report,checked=time.time())))
            print(json.dumps(report,sort_keys=True),flush=True)
            require(report["state"] != "failed","worker failed, diagnose before any retry")
            if report["state"] == "complete" or wait == 0:
                return
            remaining = deadline-time.monotonic()
            require(remaining>0,"review interval elapsed; check worker and continue monitoring")
            time.sleep(min(remaining,30))


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--job", required=True)
    parser.add_argument("--wait", type=int, default=0, help="maximum seconds to monitor")
    args = parser.parse_args()
    require(Path(args.job).name == args.job and args.job.startswith("replay-"), "invalid job")
    require(0 <= args.wait <= 111*3600, "invalid monitoring interval")
    monitor(endurance.WORK/args.job,args.wait)
