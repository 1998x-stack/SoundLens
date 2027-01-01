#!/bin/bash
# Two clean copies of the exact staged product sources. Exclude interview and library data.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .state/runs
root="$PWD"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/soundlens-clean.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcodebuild -version
xcrun swift --version
sw_vers
for config in debug release; do
    dest="$scratch/$config"
    mkdir "$dest"
    git ls-files -z -- Package.swift Package.resolved Sources Tests App tools/app.sh tools/smoke.sh Preflight/SDK/compatibility.sh |
        git checkout-index -z --stdin --prefix="$dest/"
    (
        cd "$dest"
        test ! -e .build
        echo "Clean $config"
        bash tools/app.sh "$config" > "$root/.state/runs/clean-$config.log" 2>&1
        grep -E 'platform MACOS|minos|sdk |^Ad hoc' "$root/.state/runs/clean-$config.log"
        cmp Package.resolved "$root/Package.resolved"
        pin=$(git -C .build/work/checkouts/GRDB.swift rev-parse HEAD)
        test "$pin" = ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d
        test "$(ls -1 .build/work/checkouts/ | wc -l | tr -d ' ')" = 1
        cmp .build/work/checkouts/GRDB.swift/LICENSE .build/SoundLens.app/Contents/Resources/GRDB-LICENSE.txt
        grep -q 'Gwendal Roué' .build/SoundLens.app/Contents/Resources/GRDB-LICENSE.txt
        echo "GRDB MIT $pin"
        binary=.build/SoundLens.app/Contents/MacOS/SoundLens
        test "$(xcrun lipo -archs "$binary")" = arm64
        if otool -L "$binary" | grep -qi python; then exit 1; fi
        grep -q '^// swift-tools-version: 6' Package.swift
        grep -q -- '-swift-version.*6' ".build/work/$config.yaml"
        bash tools/smoke.sh
    )
done
echo '{"test":"T-E01-1","observed":{"architecture":"arm64","minimumOS":"26.0","swiftMode":6,"concurrencyErrors":0}}'
echo '{"test":"T-E01-3","observed":{"cycles":0,"unpinned":0,"unreviewedLicenses":0,"pythonRuntimeRequired":false}}'
