"""Reconcile completed individual file tiers. Export only aggregate counters and digests."""
import argparse
import json
from pathlib import Path

import endurance as e
from state import git, require


def reconcile(job, seconds, attempt):
    plan = e.read(job/"plan.json")
    require(plan["tiers"] == e.TIERS and seconds in e.TIERS and attempt in (1, 2),
            "unknown duration or attempt")
    require(plan["realtime"] and plan["source"] == "file" and not plan["ai"] and not plan["retain"],
            "wrong workload")
    require(plan["tree"] == git("rev-parse", plan["head"]+"^{tree}"), "wrong source")
    git("merge-base", "--is-ancestor", plan["head"], "HEAD")
    for name in e.HARNESS:
        require((job/Path(name).name).read_bytes() == git("show",plan["head"]+":"+name,raw=True),
                "uncommitted harness")
    e.check(job,plan)
    require(plan["sha256"]["clip.flac"] == e.CLIP,"wrong development input")
    run = job/f"{seconds}-{attempt}"
    require((run/"result.json").is_file(),"tier incomplete")
    record = e.read(run/"result.json")
    e.validate(record,seconds)
    trace = run/"heartbeat.jsonl"
    require(record["heartbeatSHA256"] == e.sha(trace) and record["planSHA256"] == e.sha(job/"plan.json"),
            "trace or plan changed")
    owner = e.read(run/"owner.json")
    require(owner["seconds"] == seconds and owner["plan"] == record["planSHA256"],"owner mismatch")
    require(record["summary"] == e.summarize(trace,seconds),"summary mismatch")
    check_sequence(trace,record,owner)
    require(record["db"] == e.database(run,final=True),"store changed")
    require(not any((run/"store/Audio").iterdir()),"audio left behind")
    return dict(head=plan["head"],tree=plan["tree"],binary=plan["sha256"]["Evaluate"],
                fixture=e.CLIP,environment=plan["environment"],tierSeconds=seconds,attempt=attempt,
                resultSHA256=e.sha(run/"result.json"),record=record)


def check_sequence(trace, record, owner):
    previous = [0]*6
    largest = 0
    last = None
    with trace.open("rb") as stream:
        for line in stream:
            row = json.loads(line)
            if row["exit"] is None:
                require(row["worker"]["pid"] == owner["worker"],"worker changed")
            if n := row.get("native"):
                counters = [n["frames"],n["sessionNS"],n["awakeNS"],n["sourceNS"],
                            row["db"]["units"],row["observedSeals"]]
                require(all(a <= b for a,b in zip(previous,counters,strict=True)), "counter regression")
                previous = counters
                largest = max(largest,n["queueHighWater"])
            last = row
    require(last and last["exit"] == 0 and last["native"]["queueHighWater"] == largest and
            last == {k:v for k,v in record.items() if k not in
                     {"summary","heartbeatSHA256","sourceSHA256","planSHA256"}}, "terminal mismatch")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hours",type=int, choices=[1,4,8,24,72])
    parser.add_argument("--attempt",type=int,choices=[1,2],default=1)
    parser.add_argument("--job",help="pinned replay directory name, defaults to latest")
    args=parser.parse_args()
    if args.job:
        require(Path(args.job).name == args.job and args.job.startswith("replay-"),"invalid job")
        job=e.WORK/args.job
    else:
        job=e.latest()
    print(json.dumps(reconcile(job,args.hours*3600,args.attempt), sort_keys=True))
