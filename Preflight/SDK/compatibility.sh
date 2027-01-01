#!/bin/bash
# Cross-compile only. No audio devices or permission dialogs.
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk="${1:-macosx26.5}"
version=$(xcrun --sdk "$sdk" --show-sdk-version)
inspect_binary() {
    local binary="$1" metadata
    test "$(xcrun lipo -archs "$binary")" = arm64
    metadata=$(xcrun vtool -show-build "$binary")
    echo "$metadata" | grep -E 'platform|minos|sdk '
    test "$(echo "$metadata" | awk '$1=="platform" {print $2}')" = MACOS
    test "$(echo "$metadata" | awk '$1=="minos" {print $2}')" = 26.0
    test "$(echo "$metadata" | awk '$1=="sdk" {print $2}')" = "$version"
}

if [[ "${2:-}" == "--inspect" ]]; then
    inspect_binary "$3"
    exit 0
fi
scratch=$(mktemp -d "${TMPDIR:-/tmp}/soundlens-sdk.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT

# Select the SDK for both the Swift frontend and the linker.
xcrun --sdk "$sdk" swiftc --version
for target in Live Probe; do
    binary="$scratch/$target"
    xcrun --sdk "$sdk" swiftc -target arm64-apple-macosx26.0 -swift-version 6 \
        -warnings-as-errors -parse-as-library "Preflight/SDK/$target.swift" -o "$binary"
    echo "$target"
    inspect_binary "$binary"
done
