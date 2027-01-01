#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
xcrun swift --version
xcrun --sdk macosx --show-sdk-version
# On this CLT installation SwiftBuild fails before compiling the first file.
opts=(--package-path Preflight/GRDB --build-system native --force-resolved-versions)
swift build "${opts[@]}" --product StorageProbe
bin="$(swift build "${opts[@]}" --show-bin-path)/StorageProbe"
xcrun vtool -show-build "$bin" | grep -E 'platform|minos|sdk'
"$bin"
