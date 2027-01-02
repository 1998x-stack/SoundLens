#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
work=$(mktemp -d "${TMPDIR:-/tmp}/soundlens-trace.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
git ls-files -z -- Package.swift Package.resolved Sources Tests App/Info.plist tools/app.sh Preflight/SDK/compatibility.sh |
    git checkout-index -z --stdin --prefix="$work/"
cp .state/experiments/corpus/LibriSpeech/test-clean/6930/75918/6930-75918-0000.flac "$work/fixture.flac"
log="$PWD/.state/runs/trace-build.log"
cd "$work"
sw_vers
xcrun --show-sdk-version
bash tools/app.sh release >"$log" 2>&1
.build/SoundLens.app/Contents/MacOS/SoundLens --smoke --exercise --repeat-exercise "$work/fixture.flac" | tee result
python3.12 - <<'PY'
import json
from pathlib import Path
results = [json.loads(line[7:]) for line in Path("result").read_text().splitlines() if line.startswith("TIMING ")]
if len(results) != 2:
    raise ValueError('missing cold/warm trial')
for result in results:
    stamps = result["timestamps"]
    for sequence in ["intent session epoch assets format analyzerInit prepared started acquiring acquired buffer converting converted input partial projected main",
                     "input final persisted finished"]:
        values = [stamps[key] for key in sequence.split()]
        if values != sorted(values):
            raise ValueError("stage order violation")
    if result["counters"]["frames"] != 56080 or result["counters"]["droppedBuffers"] or result["gaps"]:
        raise ValueError("incomplete audio")
    print("Unoccluded partial observed:", "visible" in stamps)
PY
