"""Regression entry point. No microphone, system capture, provider calls or signing identity."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def run(*args):
    print("+", Path(args[0]).name, *args[1:], flush=True)
    subprocess.run(args, cwd=ROOT, check=True)


def check_evidence():
    trailers = subprocess.check_output(
        ["git", "log", "--format=%H%x09%(trailers:key=Task-ID,valueonly,unfold,separator=%x2C)"
         "%x09%(trailers:key=Evidence-SHA256,valueonly,unfold,separator=%x2C)"],
        cwd=ROOT, text=True)
    seen = set()
    for line in trailers.splitlines():
        sha, key, checksum = line.split("\t")
        if not key and not checksum:
            continue
        if not key or not checksum or key in seen:
            raise ValueError(f"duplicate task {key}")
        seen.add(key)
        name = f"evidence/{key}.json"
        data = subprocess.check_output(["git", "show", sha+":"+name], cwd=ROOT)
        if hashlib.sha256(data).hexdigest() != checksum or data != (ROOT/name).read_bytes():
            raise ValueError(f"changed evidence for {key}")
        artifact = json.loads(data)
        if artifact["taskID"] != key or artifact["parent"] != subprocess.check_output(
                ["git", "rev-parse", sha + "^"], cwd=ROOT, text=True).strip():
            raise ValueError(f"unexpected task ID in {name}")
    if not seen:
        raise ValueError("missing preflight history")
    print(f"Verified {len(seen)} commit trailers and matching evidence files", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", action="store_true", help="run Swift hardware and sandbox probes")
    parser.add_argument("--million", action="store_true", help="include disposable million-unit test")
    options = parser.parse_args()
    check_evidence()
    run(sys.executable, "tools/audit.py")
    run(sys.executable, "-m", "tools.check_links")
    run(sys.executable, "-m", "unittest", "-v", "tools.test_audit", "tools.test_gates",
        "tools.test_state", "tools.test_protocol", "tools.test_links", "Preflight.SDK.test_disconnected", "Preflight.SDK.test_tap", "Preflight.SDK.test_offline")
    run(sys.executable, "Preflight/SDK/check_tap.py", "Preflight/SDK/global-synced.txt")
    run(sys.executable, "Preflight/SQL/test_storage.py")
    if options.million:
        run(sys.executable, "Preflight/SQL/scale.py")
    if options.native:
        run("Preflight/GRDB/run.sh")
        run("Preflight/SDK/live.sh")
        run("Preflight/SDK/shortcut.sh", "--self-test")
        run(sys.executable, "Preflight/SDK/run.py")
    run(sys.executable, "tools/gates.py", "--status")
    print("Requested regression checks finished. Live, offline and release checks are separate.")


if __name__ == "__main__":
    main()
