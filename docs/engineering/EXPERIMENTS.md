# Experiment record

## P0-JOURNAL

Run `python3 -m unittest -v tools.test_state`. Disposable repositories test
interruption between commit and journal update, evidence mutation, corruption,
lock contention, dependencies, cancellation, preservation of foreign changes,
retry limits and push verification against a local bare remote.
See [captured results](../../evidence/P0-JOURNAL.json). This exercise does
not test product storage or power loss on physical hardware.

## Native and database preflight

The test host reported arm64, macOS 27.4 build 26D5036l, Swift 6.4.4,
macOS SDK 27.3 and Python 3.15.3. Every evidence JSON records the parent
commit and tested Git tree. The enclosing commit binds the evidence SHA-256
in its trailer. Commands run at the repository root.

| Task | Command and evidence | Observed result |
|---|---|---|
| P0-AUDIT | [python3 tools/audit.py](../../evidence/P0-AUDIT.json) | 92 generic cases replaced, eight audit tests passed |
| P0-SQL | [python3 Preflight/SQL/test_storage.py](../../evidence/P0-SQL.json) | SQLite 3.55.0, complete two-fence migration and guards, 17 cases |
| P0-GRDB | [Preflight/GRDB/run.sh](../../evidence/P0-GRDB.json) | GRDB 7.12.1 and system SQLite 3.54.0, migration rollback, concurrent snapshot, cursor atomicity, backup and independent tombstone replay |
| P0-SCALE | [python3 Preflight/SQL/scale.py](../../evidence/P0-SCALE.json) | 1,000,000 finals and search documents, five boundary lookups before and after rebuild, neighbor preserved on deletion |
| P0-SDK | [python3 Preflight/SDK/run.py](../../evidence/P0-SDK.json) | Ad hoc sandbox with no network-client entitlement, mixed-language search and native UI checks |
| P0-STREAM | [python3 Preflight/SDK/run.py](../../evidence/P0-STREAM.json) | Negotiated 16 kHz, 32 English and 39 Mandarin buffers. Partial/final counts 13/2 and 17/1 |
| P0-GATES | [python3 -m tools.test_gates](../../evidence/P0-GATES.json) | Each missing artifact, failed status or unrun status independently blocked release |
| P0-RECOVERY | [python3 -m unittest -v tools.test_state](../../evidence/P0-RECOVERY.json) | Nine tests including process exit before checkpoint, commit replay and evidence mutation |
| P0-TRACE | [python3 tools/audit.py](../../evidence/P0-TRACE.json) | Two engineering cases with independently hashed raw artifacts |

### Live observations

The [initial report](../../Preflight/SDK/live-results.json) covers an
authorized AVAudioEngine microphone check with 20 nonzero buffers, followed
by zero global callbacks. A system-only spoken count produced three silent
buffers. The [selected-process trial](../../Preflight/SDK/isolated-results.json)
failed its first child lifetime check. With a longer muted lifetime it
received 196 buffers, 108 nonzero. The [global comparison](../../Preflight/SDK/global-result.json)
received 190 buffers, none nonzero, and the fixture expired before teardown.
The [selected](../../evidence/P0-TONE.json) and
[global](../../evidence/P0-GLOBAL-PROBE.json) build checks bind the reports.
Do not infer TCC denial or acoustic fidelity from these counts.
