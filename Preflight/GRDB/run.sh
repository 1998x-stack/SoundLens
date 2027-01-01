#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk="${1:-macosx}"
version=$(xcrun --sdk "$sdk" --show-sdk-version)
xcrun --sdk "$sdk" swift --version
# On this CLT installation SwiftBuild fails before compiling the first file.
opts=(--package-path Preflight/GRDB --build-system native --force-resolved-versions)
if [[ "$sdk" != macosx ]]; then
    opts+=(--sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" --scratch-path ".state/runs/grdb${version%%.*}")
fi
xcrun --sdk "$sdk" swift build "${opts[@]}" --product StorageProbe
bin="$(xcrun --sdk "$sdk" swift build "${opts[@]}" --show-bin-path)/StorageProbe"
Preflight/SDK/compatibility.sh "$sdk" --inspect "$bin"
"$bin"
