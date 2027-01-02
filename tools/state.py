"""Single-writer local task journal. Run from the repository root, see HANDOFF.md."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import tempfile

ROOT = Path(".state")
BRANCH = "feat/soundlens-mvp"
FLOW = {
    "PENDING": {"READY"}, "READY": {"RUNNING"}, "RUNNING": {"VALIDATING"},
    "VALIDATING": {"VERIFIED", "REPAIR"}, "REPAIR": {"RUNNING"},
    "VERIFIED": {"COMMITTED", "REPAIR"}, "COMMITTED": {"DONE"},
    "BLOCKED": {"READY"}, "CANCELLED": {"READY"}, "DONE": {"DONE"},
}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def git(*args, raw=False):
    data = subprocess.check_output(["git", *args])
    return data if raw else data.decode().strip()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encode(obj):
    return json.dumps(obj, sort_keys=True).encode()


def sync_dir(directory):
    fd = os.open(directory, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def atomic(path, data):
    path.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.replace(f.name, path)
    sync_dir(path.parent)


def owns(task, name):
    return any(name == p or (p.endswith("/") and name.startswith(p))
               for p in task["expected"])


def check_assignment(tasks, task, worker):
    """Reserve delegated writes until the integration owner takes over validation."""
    require(re.fullmatch(r"[a-zA-Z0-9_-]+", worker), "invalid worker")
    active = [t for t in tasks.values() if t["state"] == "RUNNING" and t.get("worker")]
    require(len(active) < 3, "fourth worker")
    root = Path.cwd().resolve()

    def scopes(t):
        for name in t["expected"]:
            p = Path(name)
            require(not p.is_absolute() and ".." not in p.parts, "invalid scope")
            resolved = p.resolve()
            require(resolved != root and resolved.is_relative_to(root), "invalid scope")
            yield str(resolved).casefold().rstrip("/") + "/"

    requested = list(scopes(task))
    for t in active:
        require(worker != t["worker"], "busy worker")
        require(not any(a.startswith(b) or b.startswith(a)
                        for a in requested for b in scopes(t)), "overlapping scope")


def unreviewed(task):
    unstaged = git("diff", "--name-only", "--no-renames", "-z", raw=True)
    extra = git("ls-files", "--others", "--exclude-standard", "-z", raw=True)
    return [n for n in os.fsdecode(unstaged+extra).split("\0") if n and owns(task, n)]


def check_transition(old, new, tasks):
    state = new["state"]
    if not old:
        require(state == "PENDING", "missing initial task")
    else:
        before = old["state"]
        allowed = set(FLOW[before])
        if before not in {"DONE", "COMMITTED", "VERIFIED"}:
            allowed.update(["BLOCKED", "CANCELLED"])
        require(state in allowed, f"invalid transition {before} -> {state}")
        for key in ("taskID", "dependencies", "expected", "requirements", "tests"):
            require(old[key] == new[key], "task definition changed")
    if state in ("READY", "RUNNING"):
        for dep in new["dependencies"]:
            require(tasks.get(dep, {}).get("state") == "DONE", f"waiting for {dep}")
    if state in ("VERIFIED", "COMMITTED", "DONE"):
        require(new["evidence"] and new["commands"] and new["tree"], "missing evidence")


class Journal:
    def __init__(self):
        self.seq, self.prev, self.tasks = 0, "", {}
        self.path = ROOT / "events.jsonl"
        data = self.path.read_bytes() if self.path.exists() else b""
        try:
            for line in data.splitlines(keepends=True):
                event = json.loads(line)
                checksum = event.pop("sha256")
                require(line.endswith(b"\n") and checksum == digest(encode(event))
                        and event["schemaVersion"] == 1 and event["prev"] == self.prev
                        and event["sequence"] == self.seq + 1, "damaged journal")
                check_transition(self.tasks.get(event["taskID"]), event, self.tasks)
                self.apply(event, checksum)
            checkpoint = ROOT / "checkpoint.json"
            if checkpoint.exists():
                try:
                    cached = json.loads(checkpoint.read_bytes())
                except ValueError:
                    cached = {}
                require(cached.get("sequence", 0) <= self.seq, "journal suffix missing")
        except (KeyError, ValueError, TypeError):
            atomic(ROOT / "runs" / ("corrupt-" + digest(data)), data)
            raise

    def apply(self, event, checksum):
        self.tasks[event["taskID"]] = event
        self.prev = checksum
        self.seq += 1

    def record(self, key, state, **fields):
        event = dict(self.tasks.get(key, {}))
        event.update(fields)
        event.update(taskID=key, schemaVersion=1, sequence=self.seq + 1,
                     prev=self.prev, state=state)
        check_transition(self.tasks.get(key), event, self.tasks)
        checksum = digest(encode(event))
        with self.path.open("ab") as f:
            f.write(encode(dict(event, sha256=checksum)) + b"\n")
            f.flush()
            os.fsync(f.fileno())
        sync_dir(ROOT)
        self.apply(event, checksum)
        self.save()

    def save(self):
        atomic(ROOT / "tasks.jsonl", b"".join(encode(t) + b"\n" for t in self.tasks.values()))
        for file, states in [("active_task", {"RUNNING", "VALIDATING", "VERIFIED", "REPAIR"}),
                             ("blockers", {"BLOCKED"})]:
            atomic(ROOT / (file + ".json"), encode([t for t in self.tasks.values()
                                                   if t["state"] in states]))
        atomic(ROOT / "checkpoint.json", encode(dict(sequence=self.seq, sha256=self.prev,
                                                      HEAD=git("rev-parse", "HEAD"))))

    def plan(self, key, ids, expected, deps, resume):
        require(key not in self.tasks and key not in getattr(self, "history", {}), "duplicate task")
        require(all(d in self.tasks for d in deps), "unknown dependency")
        require(re.fullmatch(r"[A-Z0-9-]+", key) and ids and expected and resume,
                "missing task definition")
        require(all(re.fullmatch(r"[A-Z]\d{2}-\d+", i) for i in ids), "invalid IDs")
        self.record(key, "PENDING", attempt=0, dependencies=deps, baseHEAD=git("rev-parse", "HEAD"),
                    expected=expected + [f"evidence/{key}.json"], requirements=["R-"+i for i in ids],
                    tests=["T-"+i for i in ids], failure="", commands=[], evidence={},
                    commit="", push="NOT RUN", blocker="", resume=resume)

    def start(self, key, worker=None):
        task = self.tasks[key]
        if worker is not None:
            check_assignment(self.tasks, task, worker)
        if task["state"] in ("PENDING", "BLOCKED", "CANCELLED"):
            self.record(key, "READY")
        self.record(key, "RUNNING", attempt=task["attempt"]+1, blocker="", worker=worker,
                    baseHEAD=git("rev-parse", "HEAD"))

    def reconcile(self):
        history = {}
        for line in git("log", "--format=%H%x09%(trailers:key=Task-ID,valueonly,unfold)").splitlines():
            sha, sep, key = line.partition("\t")
            if sep and key:
                require(key not in history, f"duplicate commit for {key}")
                history[key] = sha
        self.history = history
        dirty = git("status", "--porcelain", "-uall")
        for key, task in list(self.tasks.items()):
            state = task["state"]
            if state == "VALIDATING":
                name = f"evidence/{key}.json"
                cached = ROOT/name
                known = dict(task["evidence"])
                # Only recognize our own interrupted write. Leave other files untouched.
                if cached.is_file() and Path(name).is_file() and cached.read_bytes() == Path(name).read_bytes():
                    known[name] = digest(cached.read_bytes())
                self.record(key, "REPAIR", failure="interrupted validation", evidence=known,
                            resume=f"Inspect scope, start {key}, rerun {task['commands']}")
            if state not in ("VERIFIED", "COMMITTED", "DONE"):
                require(key not in history, f"{key} commit without verification")
                continue
            sha = history.get(key)
            if not sha and state == "VERIFIED":
                if (unreviewed(task) or git("write-tree") != task["tree"] or git("rev-parse","HEAD") != task["parent"]
                        or any(not Path(n).is_file() or digest(Path(n).read_bytes()) != h
                               for n,h in task["evidence"].items())):
                    self.record(key, "REPAIR", failure="verified tree or evidence changed",
                                resume="Inspect stage, preserve unknown edits, rerun validation")
                continue
            require(sha and (not task["commit"] or task["commit"] == sha), f"{key} ancestry changed")
            require(git("rev-parse", sha+"^{tree}") == task["tree"]
                    and git("rev-parse", sha+"^") == task["parent"], "commit mismatch")
            trailer = git("show", "-s", "--format=%(trailers:key=Evidence-SHA256,valueonly)", sha)
            for name, checksum in task["evidence"].items():
                require(checksum == trailer == digest(git("show", sha+":"+name, raw=True)),
                        f"{key} evidence mismatch")
                require(Path(name).is_file() and digest(Path(name).read_bytes()) == checksum,
                        f"{name} changed or missing, preserve edits and revalidate")
            if state == "VERIFIED":
                self.record(key, "COMMITTED", commit=sha)
            if self.tasks[key]["state"] == "COMMITTED":
                self.record(key, "DONE")
        self.save()
        return dirty

    def validation(self, key, commands):
        task = self.tasks[key]
        require(commands, "specify reproducible commands")
        staged = git("diff", "--cached", "--name-only", "--no-renames", "-z").split("\0")[:-1]
        require(staged and all(owns(task, n) for n in staged), "empty or foreign stage")
        require(not unreviewed(task), "unstaged edits in test scope")
        parent = git("rev-parse", "HEAD")
        snapshot = git("write-tree")
        name = f"evidence/{key}.json"
        require(owns(task, name), "unexpected evidence path")
        if Path(name).exists():
            require(task["evidence"].get(name) == digest(Path(name).read_bytes()),
                    "unrecognized evidence file, inspect before continuing")
        self.record(key, "VALIDATING", commands=commands)
        results = []
        for command in commands:
            try:
                proc = subprocess.run(shlex.split(command), stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            except OSError as exc:
                proc = subprocess.CompletedProcess(command, 127, stdout=str(exc).encode())
            output = proc.stdout.decode(errors="replace")
            print(output, end="")
            if proc.returncode:
                signature = digest(encode([command, proc.returncode, re.sub(
                    r"0x[0-9a-f]+|\d+", "#", output.strip().split("\n")[-1])]))
                count = 1 + (task.get("repeats", 0) if signature == task["failure"] else 0)
                atomic(ROOT/"runs"/f"{key}-{task['attempt']}.log", proc.stdout)
                self.record(key, "BLOCKED" if count >= 3 else "REPAIR", repeats=count,
                            failure=signature, blocker=f"exit {proc.returncode} from {command}",
                            resume=f"Inspect local run {task['attempt']}, repair and rerun {commands}")
                raise ValueError("validation failed")
            results.append(dict(command=command, output=output, exitCode=0))
        require(git("write-tree") == snapshot and not unreviewed(task)
                and git("rev-parse", "HEAD") == parent, "inputs changed during validation")
        evidence = json.dumps(dict(taskID=key, parent=parent, testedTree=snapshot, runs=results,
                                   requirements=task["requirements"], tests=task["tests"]),
                              indent=2, ensure_ascii=False).encode() + b"\n"
        atomic(ROOT/name, evidence)
        atomic(Path(name), evidence)
        git("add", "--", name)
        self.record(key, "VERIFIED", parent=parent, tree=git("write-tree"),
                    evidence={name:digest(evidence)}, blocker="", resume=f"Review staged diff then commit {key}")

    def commit(self, key, subject):
        task = self.tasks[key]
        require(task["state"] == "VERIFIED" and task["tree"] == git("write-tree")
                and not unreviewed(task) and task["parent"] == git("rev-parse", "HEAD"), "review and validate current tree")
        require(subject and "\n" not in subject, "one-line subject required")
        git("diff", "--cached", "--check")
        git("commit", "-m", subject, "-m",
            f"Task-ID: {key}\nRequirements: {' '.join(task['requirements'])}\n"
            f"Evidence-SHA256: {next(iter(task['evidence'].values()))}")
        self.reconcile()

    def push(self, key):
        task = self.tasks[key]
        require(task["state"] == "DONE", "unverified task")
        ref = "refs/heads/"+BRANCH
        def remote():
            return git("ls-remote", "--heads", "origin", ref).split("\t")[0]
        sha = task["commit"]
        self.record(key, "DONE", push="RUNNING")
        try:
            tip = remote()
            if tip and not subprocess.run(["git", "merge-base", "--is-ancestor", sha, tip]).returncode:
                self.record(key, "DONE", push="PASS")
                return
            if sha != tip:
                if tip:
                    git("merge-base", "--is-ancestor", tip, sha)
                git("push", "origin", sha+":"+ref)
            require(remote() == sha, "remote verification failed")
        except (ValueError, subprocess.CalledProcessError):
            self.record(key, "DONE", push="FAIL", resume=f"Check remote ancestry and retry push {key}")
            raise
        self.record(key, "DONE", push="PASS")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("action", choices="status plan start verify commit block cancel push".split())
    p.add_argument("key", nargs="?")
    p.add_argument("args", nargs="*")
    p.add_argument("--deps", nargs="*", default=[])
    p.add_argument("--ids", nargs="+")
    p.add_argument("--resume")
    p.add_argument("--worker", help="delegate a task to one of at most three disjoint workers")
    a = p.parse_args()
    os.umask(0o077)
    ROOT.mkdir(exist_ok=True)
    with (ROOT/"lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(git("branch", "--show-current") == BRANCH, "unexpected branch")
        for folder in ("evidence", "runs", "experiments"):
            (ROOT/folder).mkdir(exist_ok=True)
        atomic(ROOT/"manifest.json", encode(dict(schemaVersion=1, branch=BRANCH,
               baseline="3ff8cdbbbc7b68b0c02c92e088dc44a9db8ee970")))
        j = Journal()
        dirty = j.reconcile()
        key = a.key
        if a.action == "plan":
            j.plan(key, a.ids, a.args, a.deps, a.resume)
        elif a.action == "start":
            j.start(key, a.worker)
        elif a.action == "verify":
            j.validation(key, a.args)
        elif a.action == "commit":
            j.commit(key, *a.args)
        elif a.action in ("block", "cancel"):
            require(a.resume and a.args, "provide cause and resume instructions")
            j.record(key, "BLOCKED" if a.action == "block" else "CANCELLED",
                     blocker=" ".join(a.args), failure=digest(encode(a.args)), resume=a.resume)
        elif a.action == "push":
            j.push(key)
        else:
            print(dirty)
            for name in sorted(j.history.keys() - j.tasks.keys()):
                print(name, "existing Git trailer without local task, review", j.history[name])
            for name, t in j.tasks.items():
                print(name, t["state"], t["commit"][:12], t["push"], t["blocker"])
            ready = [name for name,t in j.tasks.items() if t["state"] in
                     {"PENDING","READY","RUNNING","REPAIR","VERIFIED"} and all(
                     j.tasks.get(d,{}).get("state") == "DONE" for d in t["dependencies"])]
            if ready:
                first = min(ready, key=lambda n: (j.tasks[n]["state"] != "VERIFIED", n.split("-")[0], ready.index(n)))
                print("Resume", first, j.tasks[first]["resume"])


if __name__ == "__main__":
    main()
