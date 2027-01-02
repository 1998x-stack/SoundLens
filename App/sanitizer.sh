#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
log="$PWD/.state/runs/thread-sanitizer.log"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/sl-race.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
git ls-files -z -- Package.swift Package.resolved Sources Tests | git checkout-index -z --stdin --prefix="$scratch/"
cd "$scratch"
swift test --build-system native --force-resolved-versions --sanitize thread --filter SwitchTests >"$log" 2>&1
test -f .build/debug/SoundLensPackageTests.xctest/Contents/MacOS/SoundLensPackageTests
grep -q 'sanitize=thread' .build/debug.yaml
if grep -q 'WARNING: ThreadSanitizer' "$log"; then exit 1; fi
grep -E '^Permission suspended|^File pause|^Race stateRegressions|^✔ Test run' "$log"
grep -q '^Race stateRegressions=0 leasesAfterStop=0$' "$log"
echo '{"test":"T-E01-2","observed":{"stateRegressions":0,"dataRaces":0,"leasesAfterStop":0}}'
