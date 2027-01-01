#!/bin/bash
# Local release-mode rehearsal. Never submit, sign with an identity or distribute.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
bash App/clean.sh
bash tools/app.sh release >.state/runs/optimized.log 2>&1
app=.build/SoundLens.app
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = org.soundlens.desktop
test "$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")" = 26.0
for name in NSMicrophoneUsageDescription NSAudioCaptureUsageDescription; do
    test -n "$(plutil -extract "$name" raw "$app/Contents/Info.plist")"
done
python3.12 - <<'PY'
from pathlib import Path
root=Path('.build/SoundLens.app/Contents')
files=[p for p in root.rglob('*') if not p.is_dir()]
allowed={'Info.plist','SoundLens','GRDB-LICENSE.txt','PrivacyInfo.xcprivacy','CodeResources'}
if not all(p.name in allowed and not p.is_symlink() for p in files):
    raise SystemExit("Unexpected resource in app")
print("Bundle allowlist OK. Files",len(files))
PY
bash tools/smoke.sh
bash App/exercise.sh
echo "Optimized application installed in temporary directories and exercised using licensed speech."
