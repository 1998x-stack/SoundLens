#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
log=.state/runs/recovery-swift.log
swift test --force-resolved-versions --build-system native --scratch-path .build/work >"$log" 2>&1
grep -E '^(\{|✔ Test run|Test Suite .All tests.|.* tests passed|native audio|➜ Test .*skipped|ring capacity=|Owned lecture|SpeechTranscriber realtime=)' "$log"
python3.12 App/commands.py
python3.12 App/views.py
bash App/sanitizer.sh
python3.12 App/Acceptance/session.py
for pair in SL_PRESSURE:sustainedDiskPressure SL_SPEAKER_LABELS:speakerOverlay; do
    log=".state/runs/${pair#*:}.log"
    env "${pair%:*}=1" swift test --build-system native --scratch-path .build/work \
        --force-resolved-versions --filter "${pair#*:}" >"$log" 2>&1
    grep '^{' "$log"
done
