# SoundLens

Native, local-first audio intelligence for macOS. This branch contains
engineering preflight checks. No installable application or release is available.

## Reproduce preflight

Use a full checkout with Git history, Python 3.11+ with SQLite FTS5 and an
interactive Apple Silicon Mac. Python is for engineering checks only.
The native runner requires Swift 6.2+, the macOS 26+ SDK and the speech
assets and voices listed in [the native probe guide](Preflight/SDK/README.md).
The first SwiftPM build fetches the pinned GRDB dependency.

```sh
python3 tools/preflight.py
python3 tools/preflight.py --native --million
Preflight/SDK/compatibility.sh macosx26.5
Preflight/GRDB/run.sh macosx26.5
python3 tools/audit.py --matrix
python3 tools/gates.py --status
```

The two SDK-specific commands require the installed 26.5 SDK.
The extended run needs 4 GiB free and a stable foreground application.
It shows a small temporary panel and briefly registers a shortcut. It uses
synthetic speech and does not launch any live capture. The separate
[hardware procedures](Preflight/SDK/README.md) require explicit authorization.

[Progress](docs/engineering/PROGRESS.md) · [Reproduction notes](docs/engineering/EXPERIMENTS.md) ·
[Resume work](docs/engineering/HANDOFF.md) · [Acceptance](docs/acceptance/README.md) ·
[Specification index](docs/specifications/00_MASTER_SPEC.md)

`python3 tools/gates.py` currently exits nonzero. All twelve mandatory gates
and a complete requirement audit are necessary for a release.
