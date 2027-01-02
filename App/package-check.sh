#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
bash App/installed.sh
bash tools/app.sh release >.state/runs/recovered-release.log 2>&1
grep -E '^ *(minos|sdk|platform MACOS|Ad hoc)' .state/runs/recovered-release.log
codesign --verify --strict --deep .build/SoundLens.app
python3.12 - <<'PY'
from pathlib import Path
import hashlib
import subprocess
import json
binary = Path('.build/SoundLens.app/Contents/MacOS/SoundLens')
p = subprocess.run([binary,'--smoke'],capture_output=True,timeout=30,check=True)
if b"SoundLens launch OK" not in p.stdout:
    raise ValueError("no idle launch confirmation")
print(json.dumps(dict(bytes=binary.stat().st_size,sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
                      directTemporaryLibraryLaunch=True)))
PY
