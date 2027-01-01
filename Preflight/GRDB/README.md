# Native storage preflight

Run `Preflight/GRDB/run.sh` at repository root on an arm64 Mac. The only
external package is GRDB.swift 7.12.1 pinned in Package.resolved to
ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d. Its MIT license requires retaining
the copyright and permission notice when distributing copies. Check the
pinned checkout's LICENSE before distribution. No runtime Python dependency.

This probe uses Swift 6 and the system SQLite. It reads both SQL blocks
from spec 06 and shares migration 3 and transactional fixtures with the
portable tests. A failed upgrade must leave the prior data and migration
history unchanged. The online backup is a private test copy. Before testing
retrieval from the restored library, the probe revokes grants and replays
a separately reopened unit deletion ledger. No archive is published.
All database files live in a disposable temporary directory.

On the tested command line tools, SwiftPM's default SwiftBuild failed during
initialization with “Unknown error parsing property list”. The script explicitly
selects the deprecated native build system. Recheck the default with
`swift build --package-path Preflight/GRDB --force-resolved-versions`
on a full Xcode installation. A command line probe cannot establish G01.

To build explicitly against the macOS 26.5 SDK run
`Preflight/GRDB/run.sh macosx26.5`. This uses a separate scratch directory
under .state/runs. Both variants inspect the linked Mach-O metadata and run
the database tests on the current host. The native search experiment
indexes synthetic mixed-language text using NLTokenizer, stores a version
with the projection and performs bound FTS5 lookups after a reopen. It
tests width and case normalization, literal operators, score direction,
stable ties, rollback and deletion. This is a correctness test only.
