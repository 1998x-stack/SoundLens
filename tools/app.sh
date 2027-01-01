#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
config="${1:-debug}"
[[ "$config" = debug || "$config" = release ]]
test "$(uname -m)" = arm64
swift build --build-system native --scratch-path .build/work --force-resolved-versions --product SoundLens -c "$config"
bin=$(swift build --build-system native --scratch-path .build/work --show-bin-path -c "$config")
app="$PWD/.build/SoundLens.app"
stage=$(mktemp -d "$PWD/.build/assemble.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
contents="$stage/SoundLens.app/Contents"
mkdir -p "$contents"/{MacOS,Resources}
cp App/Info.plist "$contents/"
cp "$bin/SoundLens" "$contents/MacOS/"
cp .build/work/checkouts/GRDB.swift/LICENSE "$contents/Resources/GRDB-LICENSE.txt"
for bundle in "$bin"/GRDB*.bundle; do
    if test -d "$bundle"; then cp -R "$bundle" "$contents/Resources/"; fi
done
plutil -lint "$contents/Info.plist"
codesign --force --sign - --timestamp=none "$stage/SoundLens.app"
codesign --verify --strict "$stage/SoundLens.app"
Preflight/SDK/compatibility.sh macosx --inspect "$contents/MacOS/SoundLens"
if test -d "$app"; then mv "$app" "$stage/previous.app"; fi
mv "$stage/SoundLens.app" "$app"
echo 'Ad hoc development build at .build/SoundLens.app'
