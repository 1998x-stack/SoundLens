#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
file="$PWD/.state/experiments/corpus/LibriSpeech/test-clean/6930/75918/6930-75918-0000.flac"
test -s "$file"
work=$(mktemp -d "${TMPDIR:-/tmp}/soundlens.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
ditto .build/SoundLens.app "$work/SoundLens.app"
cp "$file" "$work/fixture.flac"
file="$work/fixture.flac"
for n in 1 2 3; do
    touch "$work/log$n"
    open -n -g -W --stdout "$work/log$n" "$work/SoundLens.app" --args --smoke --exercise "$file"
    grep -E '^(UI library|partialSeconds=|UI exercise failed)' "$work/log$n"
    grep -q '^UI library' "$work/log$n"
done
