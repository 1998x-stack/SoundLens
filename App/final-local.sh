#!/bin/bash
# Repeatable independent checks, safe with a regular development app already open.
# Requires local licensed clips and speech assets. Never starts live capture.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
python3.12 tools/preflight.py --million >.state/runs/portable-local.log 2>&1
grep -E '^(Ran |OK$|transcript_units |search_documents |reopen |rebuild |deleted final|Verified )' .state/runs/portable-local.log
python3.12 tools/endurance_test.py
python3.12 -m unittest Preflight.SDK.test_disconnected
python3.12 Benchmarks/corpus.py
python3.12 Benchmarks/expanded.py
python3.12 Benchmarks/test_metrics.py
python3.12 Benchmarks/test_paired.py
python3.12 Benchmarks/check.py
bash App/regression.sh
python3.12 App/loopback.py
bash App/receipts.sh
python3.12 Tests/IntelligenceTests/provider.py
python3.12 App/fault.py 2>.state/runs/local-fault.log
python3.12 App/archive.py
python3.12 tools/gates.py --status
