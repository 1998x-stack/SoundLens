#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
python3.12 App/canary.py
python3.12 Tests/IntelligenceTests/provider.py
