#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
corpus=".state/experiments/corpus"
python3.12 Benchmarks/corpus.py
swift build --build-system native --scratch-path .build/work --force-resolved-versions --product Evaluate >.state/runs/evaluator.log 2>&1
run=$(mktemp -d .state/experiments/test.XXXXXXXX)
.build/work/debug/Evaluate "$corpus/manifest.jsonl" "$run/observed.jsonl" "$1"
python3.12 Benchmarks/score.py "$run/observed.jsonl" --split "$1"
