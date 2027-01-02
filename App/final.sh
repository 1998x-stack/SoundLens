#!/bin/bash
# Local candidate checks. Does not request capture or call remote inference.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
python3.12 tools/audit.py
python3.12 tools/preflight.py --million >.state/runs/final-portable.log 2>&1
grep -E '^(Ran |OK$|transcript_units |search_documents |reopen |rebuild |deleted final|Verified )' .state/runs/final-portable.log
bash App/verify.sh
python3.12 App/loopback.py
python3.12 App/range.py
python3.12 App/scope.py
python3.12 App/canary.py
python3.12 App/fault.py 2>.state/runs/final-fault.log
bash App/candidate.sh
