"""Rebuild each product milestone independently. Never launch live audio."""
from hashlib import sha256
import json
import os
import plistlib
from pathlib import Path
import subprocess
import tempfile

MILESTONES = ["P1-NATIVE", "P2-REPLAY", "P3-CONTROLS", "P4-PORTABLE", "P5-APP", "P6-RANGE", "P7-VERIFY"]
RUNS = Path(".state/runs").resolve()


def git(*args):
    return subprocess.check_output(["git", *args])


def main():
    os.umask(0o077)
    RUNS.mkdir(parents=True, exist_ok=True)
    previous = None
    for task in MILESTONES:
        matches = git("log", "--format=%H", "--grep=^Task-ID: " + task + "$").decode().splitlines()
        if len(matches) != 1:
            raise ValueError("Expected one milestone")
        commit, = matches
        trailer = git("show", "-s", "--format=%(trailers:key=Evidence-SHA256,valueonly)", commit).decode().strip()
        data = git("show", commit + ":evidence/" + task + ".json")
        record = json.loads(data)
        if (sha256(data).hexdigest() != trailer or not record['runs'] or
                not all(run['exitCode'] == 0 for run in record['runs']) or record['taskID'] != task or
                git("diff", "--name-only",record["testedTree"],commit).decode().splitlines() != ["evidence/"+task+".json"]):
            raise ValueError("Missing milestone evidence")
        if previous:
            git("merge-base", "--is-ancestor", previous, commit)
        previous = commit
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            # Never check out the interview, local diagnostic files or user recordings.
            archive = git("archive",commit,"--","Package.swift","Package.resolved","Sources","Tests",
                          "App","tools/app.sh","tools/smoke.sh","Preflight/SDK/compatibility.sh")
            subprocess.run(["tar","-xf","-","-C",folder],input=archive,check=True)
            log = RUNS/("replay-"+task+".log")
            with log.open("wb") as handle:
                for command in ("tools/app.sh","tools/smoke.sh"):
                    if command == "tools/smoke.sh":
                        # The development app can already be open. Avoid routing
                        # an archived smoke request to its real library.
                        bundle = folder / ".build/SoundLens.app"
                        info = bundle / "Contents/Info.plist"
                        values = plistlib.loads(info.read_bytes())
                        values["CFBundleIdentifier"] = "org.soundlens.replay." + task.lower()
                        info.write_bytes(plistlib.dumps(values))
                        subprocess.run(["codesign","--force","--sign","-","--timestamp=none",bundle],
                                       stdout=handle,stderr=subprocess.STDOUT,check=True)
                    subprocess.run(["bash",command],stdout=handle,stderr=subprocess.STDOUT,
                                   check=True,cwd=folder,timeout=300 if command.endswith("app.sh") else 30)
            if "SoundLens launch OK" not in log.read_text():
                raise ValueError("No completed smoke report")
            print(task,commit,"build=0 isolated-bundle-id smoke=0 validated",flush=True)
    print(json.dumps(dict(test="T-E04-1",observed=dict(dependencyViolations=0,
        unrunnableSlices=0,unevidencedPromotions=0),details=dict(milestones=MILESTONES,
        commands=["bash tools/app.sh","bash tools/smoke.sh"])),sort_keys=True))


if __name__ == "__main__":
    main()
