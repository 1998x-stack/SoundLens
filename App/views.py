"""Exercise the production SwiftUI detail selection in two isolated test processes."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

os.umask(0o077)
reports = []
with tempfile.TemporaryDirectory(prefix="sl-views-") as root:
    for phase in ["seed","reopen"]:
        dest = Path(f".state/runs/view-{phase}.log")
        dest.parent.mkdir(exist_ok=True,parents=True)
        with dest.open("wb") as stream:
            result = subprocess.run(["swift","test","--build-system","native","--scratch-path",".build/work",
                        "--force-resolved-versions","--filter","inspectWorkspace"],
                        stdout=stream,stderr=subprocess.STDOUT,timeout=120,
                        env=dict(os.environ,SL_VIEW_FIXTURE=root,SL_VIEW_PHASE=phase))
        if result.returncode:
            raise SystemExit(f"View inspection failed. See {dest}")
        report, = [json.loads(line[5:]) for line in dest.read_text().splitlines() if line.startswith("VIEW ")]
        reports.append(report)
if not all(r["http"] == 0 and r["aiDisabled"] and r["candidate"] and r["provenance"] and r["rawVisible"]
           and r["raw"]=="15 mg" and r["correct"]==3 for r in reports):
    raise SystemExit("Workspace verification failed")
if len({r["id"] for r in reports})!=1 or len({r["digest"] for r in reports})!=1:
    raise SystemExit("Original changed on reopen")
print(json.dumps(dict(test="T-U03-2",observed=dict(raw=reports[-1]["raw"],provenanceVisible=reports[-1]["provenance"],
                  rawMutations=len({r["digest"] for r in reports})-1),details=dict(processes=2))))
print("Both application UI fixtures selected two segments and one thought. Provider disabled.")
print(json.dumps(dict(test="T-U06-1",observed=dict(correctDetails=reports[-1]["correct"],
    remoteCalls=sum(r["http"] for r in reports)),details=dict(providerEnabled=False,
    scope="offscreen SwiftUI details; Foundation URL observer"))))
