#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
Preflight/GRDB/run.sh > .state/runs/legacy-grdb.log 2>&1
grep -E '^(PASS|SQLite|Apple Swift version)' .state/runs/legacy-grdb.log
swift test --build-system native --scratch-path .build/work --force-resolved-versions --filter StorageTests >.state/runs/legacy-store.log 2>&1
grep -E '^(\{|✔ Test run)' .state/runs/legacy-store.log
python3.12 Tests/IntelligenceTests/provider.py
