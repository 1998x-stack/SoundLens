"""Run production commands at their in-process event boundary, with an isolated library."""
from pathlib import Path
import subprocess
import json
import os

os.umask(0o077)
log = Path(".state/runs/commands.log")
log.parent.mkdir(exist_ok=True, parents=True)
with log.open("wb") as stream:
    result = subprocess.run(["swift","test","--build-system","native","--scratch-path",".build/work",
                              "--force-resolved-versions","--filter","CommandTests"],
                             stdout=stream, stderr=subprocess.STDOUT, timeout=240)
if result.returncode:
    raise SystemExit("Inspect .state/runs/commands.log")
rows = [json.loads(line) for line in log.read_text().splitlines() if line.startswith("{")]
if {r["test"] for r in rows} != {"T-A04-1","T-A04-2","T-U04-2"}:
    raise SystemExit("Missing command observations")
for row in rows:
    print(json.dumps(row, sort_keys=True))
print("File sources, application-level key events and authorization continuation. No physical key or permission changes.")
