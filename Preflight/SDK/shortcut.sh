#!/bin/bash
# Registration only by default. --listen waits for one physical shortcut.
set -euo pipefail
cd "$(dirname "$0")"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/soundlens-key.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -target arm64-apple-macosx26.0 -swift-version 6 -warnings-as-errors \
    -parse-as-library HotKey.swift -o "$scratch/HotKey"
"$scratch/HotKey" "$@"
