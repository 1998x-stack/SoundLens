#!/bin/bash
# Build by default. An explicit live flag launches a prompt-capable bundle.
set -euo pipefail
cd "$(dirname "$0")"
umask 077
scratch=$(mktemp -d "${TMPDIR:-/tmp}/soundlens-probe.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/SoundLens Probe.app"
bin="$app/Contents/MacOS/SoundLensProbe"
mkdir -p "$(dirname "$bin")"
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
xcrun swiftc -swift-version 6 -target arm64-apple-macosx26.0 -parse-as-library -O Live.swift -o "$bin"
codesign --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "mic and system probe built, ad hoc signature verified"
if [[ "$#" == 0 ]]; then exit 0; fi
if [[ "$#" != 1 || ( "$1" != --live-counts && "$1" != --system-count && "$1" != --isolated-tone && "$1" != --global-tone ) ]]; then exit 64; fi
touch "$scratch/report"
open -n -W --stdout "$scratch/report" "$app" --args "$1"
cat "$scratch/report"
grep -qx 'live probe finished' "$scratch/report"
if grep -qE 'BLOCKED|FAIL|inconclusive' "$scratch/report"; then exit 1; fi
