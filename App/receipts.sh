#!/bin/bash
# Exercise saved per-source receipts, disclosure boundaries and model lifecycle.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
log=.state/runs/receipt-store.log
SL_PRESSURE=1 swift test --build-system native --scratch-path .build/work --force-resolved-versions \
    --filter 'CursorTests|AnalysisTests|sustainedDiskPressure' >"$log" 2>&1
grep -E '^(\{|✔ Test run)' "$log"
python3.12 App/window.py
python3.12 App/range.py
python3.12 App/scope.py --listing
python3.12 App/canary.py
python3.12 App/local.py
