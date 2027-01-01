#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/soundlens.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
ditto .build/SoundLens.app "$work/SoundLens.app"
codesign --verify --strict "$work/SoundLens.app"
touch "$work/result"
open -n -g -W --stdout "$work/result" "$work/SoundLens.app" --args --smoke
grep -F 'SoundLens launch OK' "$work/result"
