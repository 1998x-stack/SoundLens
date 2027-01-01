#!/bin/bash
set -euo pipefail
sw_vers
uname -m
xcodebuild -version
xcrun --show-sdk-version
swift --version
swift build --package-path Preflight/GRDB --force-resolved-versions
"$(swift build --package-path Preflight/GRDB --show-bin-path)/StorageProbe"
python3.12 Preflight/SDK/run.py
python3.12 tools/preflight.py --million
