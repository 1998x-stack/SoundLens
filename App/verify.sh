#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
export LC_ALL=en_US.UTF-8
bash tools/app.sh >.state/runs/package.log 2>&1
grep -E 'platform MACOS|minos|sdk |^Ad hoc' .state/runs/package.log
bash tools/smoke.sh
swift test --force-resolved-versions --build-system native --scratch-path .build/work >.state/runs/swift.log 2>&1
grep -E '^(\{|✔ Test run|Test Suite .All tests.|.* tests passed|native audio|➜ Test .*skipped|ring capacity=|Owned lecture|SpeechTranscriber realtime=)' .state/runs/swift.log
