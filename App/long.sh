#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
swift build --build-system native --scratch-path .build/work --force-resolved-versions --product Evaluate >.state/runs/long-build.log 2>&1
.build/work/debug/Evaluate --long "${1:-60}" "${2:-fast}"
