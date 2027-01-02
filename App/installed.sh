#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
base="$PWD"
fixture="$PWD/.state/experiments/corpus/LibriSpeech/test-clean/6930/75918/6930-75918-0000.flac"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/soundlens-verify.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
sw_vers
xcodebuild -version
swift --version
xcrun --show-sdk-version
for config in debug release; do
    dest="$scratch/$config"
    mkdir "$dest"
    git ls-files -z -- Package.swift Package.resolved Sources Tests App/Info.plist App/installation.py tools/app.sh Preflight/SDK/compatibility.sh |
        git checkout-index -z --stdin --prefix="$dest/"
    (
        cd "$dest"
        test ! -e .build
        log="$base/.state/runs/install-$config.log"
        bash tools/app.sh "$config" >"$log" 2>&1
        grep -E '^ *(minos|sdk|platform MACOS|Ad hoc)' "$log"
        cmp Package.resolved "$base/Package.resolved"
        pin=$(git -C .build/work/checkouts/GRDB.swift rev-parse HEAD)
        test "$pin" = ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d
        cmp .build/work/checkouts/GRDB.swift/LICENSE .build/SoundLens.app/Contents/Resources/GRDB-LICENSE.txt
        grep -q -- '-swift-version.*6' ".build/work/$config.yaml"
        python3.12 App/installation.py "$config" "$fixture"
    )
done
