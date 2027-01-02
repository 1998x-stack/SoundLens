# MVP requirement and release evidence

**69 of 92 cases have scoped PASS records**. The remaining 23 are NOT RUN in the [result index](../acceptance/results.json). See the gate inventory for independent release decisions. Regenerate the authoritative case list with `python3.12 tools/audit.py --matrix` and check release decisions with `python3.12 tools/gates.py`.

P6-RUN and the older P6-HOUR each cover a full hour at real-time speed on licensed repeated input. P6-LONG measures accelerated throughput separately. G10 still requires real elapsed time on representative workloads.

Read each row with its [fixture and assertions](../acceptance/cases.tsv). A run beside NOT RUN covers related behavior only. PASS covers the named fixture. In particular, P0-TRANSACTIONS uses the preflight store, P0-CORPUS checks evaluation tooling and P5-APP uses a local fixture server. None establishes release readiness. P7-LOCAL isolates the storage process from networking while leaving the host connected. A dash indicates no applicable run or implementation. L120 is the [two-hour live procedure](../acceptance/README.md).

See the [baseline gap classification](../acceptance/gaps.tsv) for all 36 original gaps and corresponding evidence. The [case catalog](../acceptance/cases.tsv) and result index provide the exact procedure and source hashes.

## File lookup

Swift names omit the directory and `.swift`. Test methods appear after the file name. Each run ID resolves to `evidence/<ID>.json`. Each PASS report is in `docs/acceptance/reports/<test>.json`.

- `Sources/Audio/` — AudioEpoch, Capture, Chunks, Streaming
- `Sources/Core/` — AudioFiles, Intent, Media, SessionController
- `Sources/Evaluate/` — Evaluate, Long
- `Sources/Intelligence/` — Grounded, PrivacyGateway, Provider
- `Sources/SoundLens/` — Assistant, AssistantPane, Exercise, HotKeys, NoteEditor, Recorder, Resources, SoundLens, Workspace
- `Sources/Storage/` — Analysis, Backup, Deletion, Export, Index, Knowledge, Library, Migrations, Range
- `Tests/AudioTests/` — AudioTests, MeasuredTests
- `Tests/CoreTests/` — MediaTests, RecoveryTests, SessionTests, SwitchTests
- `Tests/IntelligenceTests/` — CanaryTests, CommandTests, GatewayTests, GroundedTests, LibraryTests, RangeTests, ResourceTests, ScopeTests, ViewTests, WorkflowTests
- `Tests/StorageTests/` — AnalysisTests, FaultTests, LocalTests, ProvenanceTests, Retrieval, StorageTests

The native build and launch runners are `tools/app.sh`, `tools/smoke.sh` and `App/verify.sh`. The UI exercise uses `App/exercise.sh`. The file pipeline uses `App/file-test.sh`. Provider tests run via `Tests/IntelligenceTests/provider.py` and `App/loopback.py`. The historical GRDB probe runs via `Preflight/GRDB/run.sh`.


## Product

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-P01-1 | T-P01-1 | NOT RUN | AudioEpoch, Recorder | Exercise | P3-UI | Disconnected 60 s live lecture and egress trace. |
| R-P01-2 | T-P01-2 | PASS | Library, Export | ProvenanceTests | P6-SOURCES | Both source references survived export with the same IDs and times. |
| R-P01-3 | T-P01-3 | PASS | Index | LocalTests, local | P7-RECEIPTS | Search found both sessions and reopened the source rows without HTTP traffic. |
| R-P02-1 | T-P02-1 | PASS | SoundLens, Library, Index | App/lecture.py, LectureTests | P7-LECTURE-WALL | Original bilingual lesson with local synthetic narration. Timed bookmark and matching source after relaunch. |
| R-P02-2 | T-P02-2 | PASS | SoundLens, SessionController, AudioEpoch | App/scenarios.py, ScenarioTests | P7-ROLES | Three scripted synthetic scenarios through one real native file pipeline, including a video track. |
| R-P03-1 | T-P03-1 | NOT RUN | SessionController, Library, Index | Exercise | P3-UI | L120 offline, relaunch, export and restore. |
| R-P03-2 | T-P03-2 | NOT RUN | AssistantPane, Provider | GatewayTests, WorkflowTests | P5-APP | Authorized remote provider over a recording lifecycle. |
| R-P03-3 | T-P03-3 | PASS | Assistant, PrivacyGateway | RangeTests, range | P7-RECEIPTS | Only whole finals inside 2–4 s of the authorized segment. |
| R-P04-1 | T-P04-1 | NOT RUN | SoundLens, Recorder | tools/smoke.sh | P3-UI | Cancel and start with microphone already authorized. |
| R-P04-2 | T-P04-2 | NOT RUN | SessionController, Library | Exercise | P3-UI | L120 with six live thoughts and four segments. |
| R-P04-3 | T-P04-3 | PASS | SessionController, AudioEpoch | App/Acceptance/session.py | P7-CUE-RECHECK | Application N event between buffers with 576,000 sequential frames, no input restart. |
| R-P05-1 | T-P05-1 | PASS | Library, Deletion, Index | StorageTests.forgetAndRestore | P7-LEGACY | Independent thought remained searchable at its timestamp. |
| R-P05-2 | T-P05-2 | NOT RUN | SessionController, Capture | AudioTests.generationIsolation | P3-CONTROLS | Deny and grant microphone during real external playback. |
| R-P06-1 | T-P06-1 | NOT RUN | SessionController, Chunks | L120 | — | 8 h and 24 h frame reconciliation. |
| R-P06-2 | T-P06-2 | NOT RUN | AudioEpoch, Evaluate | Benchmarks/expanded.py | P6-SAMPLE | 68 files in four groups. Separate clean and general Mandarin strata still missing. |
| R-P06-3 | T-P06-3 | PASS | PrivacyGateway, Deletion | CanaryTests, canary | P7-RECEIPTS | Revoked grant sent no bytes, deleted canaries absent after restore. |

## User interface

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-U01-1 | T-U01-1 | PASS | Recorder, SoundLens, Workspace | App/Acceptance/session.py | P7-CUE-RECHECK | Compact, captions and focus plus library in one file session. |
| R-U01-2 | T-U01-2 | NOT RUN | Recorder, Workspace | tools/smoke.sh | P3-UI | VoiceOver, keyboard, reduced motion and transparency. |
| R-U02-1 | T-U02-1 | NOT RUN | SoundLens | tools/smoke.sh | P3-UI | Non-key launch observed. Verify TextEdit caret during hotkey use. |
| R-U02-2 | T-U02-2 | PASS | SoundLens, Recorder | App/Acceptance/session.py | P7-CUE-RECHECK | Recording image persisted during 30 s hidden. No missing file frames. |
| R-U02-3 | T-U02-3 | NOT RUN | SoundLens | Manual display removal | — | Physical secondary-display removal with live capture. |
| R-U03-1 | T-U03-1 | PASS | SessionController, Library | SessionTests.finalAndPartial | P7-REGRESS | Stable A plus revised BC, duplicate final and late partial. |
| R-U03-2 | T-U03-2 | PASS | Workspace, Library | ViewTests, views | P7-REGRESS | Both processes rendered the derivative and provenance, then the immutable original. |
| R-U03-3 | T-U03-3 | PASS | Workspace | SpeakerTests | P7-REGRESS | Actual timeline toggle distinguished external and thought sources. Both speakers remained unknown. |
| R-U04-1 | T-U04-1 | NOT RUN | HotKeys, Workspace | Preflight/SDK/shortcut.sh | P0-KEY | Occupied binding, relaunch and actual custom delivery. |
| R-U04-2 | T-U04-2 | PASS | HotKeys, Intent | CommandTests, commands | P7-CUE-RECHECK | Two commands after 10 repeated downs, release and second press. Handler only. |
| R-U04-3 | T-U04-3 | NOT RUN | SoundLens, SessionController | SessionTests.stopDuringStart | P3-UI | Cancel and confirm stop during active thought. |
| R-U05-1 | T-U05-1 | PASS | Assistant, Analysis | ScopeTests, App/scope.py | P7-RECEIPTS | Only committed A and then committed B reached loopback. |
| R-U05-2 | T-U05-2 | PASS | Assistant, SessionController | RangeTests, range | P7-RECEIPTS | Repeated transaction notifications produced no duplicate results. |
| R-U05-3 | T-U05-3 | PASS | PrivacyGateway | GatewayTests, provider.py | P5-APP | Loopback thought canary sent only with separate grant. |
| R-U06-1 | T-U06-1 | PASS | Workspace, Index | ViewTests, views | P7-REGRESS | Three selections resolved to matching detail text and IDs with AI disabled. |
| R-U06-2 | T-U06-2 | PASS | Index, Assistant | LocalTests, local | P7-RECEIPTS | One raw, one thought and one prior AI item matched SQLite inside the isolated store. |
| R-U06-3 | T-U06-3 | PASS | Workspace, AudioFiles | RecoveryTests | P7-CUE-RECHECK | Two citations, only the retained source played in a muted player. |

## Audio

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-A01-1 | T-A01-1 | NOT RUN | SessionController, Capture | AudioTests.generationIsolation | P3-CONTROLS | 1,000 hardware switches and delayed buffers. |
| R-A01-2 | T-A01-2 | NOT RUN | Media, SessionController | MediaTests.ownedPauseOnly | P6-RESOURCE | Local player tested. Exercise full thought transitions and live exclusion. |
| R-A01-3 | T-A01-3 | NOT RUN | SessionController, Library | StorageTests.segmentAndSourceBoundary | P4-PORTABLE | Ten-second live microphone interval with gap timestamps. |
| R-A02-1 | T-A02-1 | PASS | Capture, Chunks, Streaming | MeasuredTests | P6-WATCH | 124,800 PCM samples matched bit-for-bit through the ring and CAF writer. |
| R-A02-2 | T-A02-2 | PASS | AcousticCues, AudioEpoch, Chunks | CueTests | P7-CUE-RECHECK | Negative activity gate, all 56,534 file frames written and queued. |
| R-A02-3 | T-A02-3 | NOT RUN | Capture | Manual microphone check | — | No enhancement enabled. Verify live microphone without reference. |
| R-A03-1 | T-A03-1 | PASS | Chunks, AudioFiles, Library | FaultTests, App/fault.py | P6-FAULT | Two reopens, one repair, one explicit gap. No automatic recording. |
| R-A03-2 | T-A03-2 | PASS | AudioEpoch, SessionController | CueTests | P7-CUE-RECHECK | Audio remained until the actual reader released the final, even after cue failure. |
| R-A03-3 | T-A03-3 | PASS | AudioFiles | RecoveryTests | P7-CUE-RECHECK | Rejected ASR commit, available at 86,399 s, expired at 86,400 s. |
| R-A04-1 | T-A04-1 | PASS | SessionController, AudioEpoch | CommandTests, commands | P7-CUE-RECHECK | Single finalization, no open leases or additional frames after late authorization. |
| R-A04-2 | T-A04-2 | PASS | SessionController, Capture | CommandTests, commands | P7-CUE-RECHECK | Generation 7 late level and EOF rejected during generation 8. |
| R-A04-3 | T-A04-3 | NOT RUN | Capture | AudioTests.concurrentOwnership | P3-CONTROLS | Profile allocations, blocking and I/O in live callback. |

## Speech

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-S01-1 | T-S01-1 | NOT RUN | AudioEpoch, Streaming | AudioTests.nativeStreaming, Evaluate | P1-NATIVE | Repeat with host disconnected and inspect network activity. |
| R-S01-2 | T-S01-2 | NOT RUN | — | Paired corpus procedure | — | No approved auxiliary model, runtime or paired evidence. |
| R-S02-1 | T-S02-1 | PASS | AudioEpoch, SessionController | RecoveryTests | P7-CUE-RECHECK | Apple progressive synthetic speech, no duplicate on final replay. |
| R-S02-2 | T-S02-2 | PASS | Library, Migrations | ProvenanceTests | P6-SOURCES | Store refused stale and crossing writes. |
| R-S03-1 | T-S03-1 | PASS | AcousticCues, AudioEpoch | CueTests | P7-CUE-RECHECK | Disabled and invalid-channel observer runs both searched and cleaned up. File diagnostics only. |
| R-S03-2 | T-S03-2 | PASS | Library, Export | LocalTests, local | P7-RECEIPTS | No speaker row. Missing optional JSON speaker decoded as null and external source resolved. |
| R-S04-1 | T-S04-1 | PASS | Library, Migrations | StorageTests.immutableFinalAndReplay | P7-LEGACY | Fixed final survived duplicate and overwrite attempts. |
| R-S04-2 | T-S04-2 | PASS | Analysis, Migrations | AnalysisTests.rawAndRevisions | P7-RECEIPTS | Two linked AI revisions with model and unchanged raw text. |
| R-S05-1 | T-S05-1 | PASS | AudioEpoch, Workspace | App/Acceptance/session.py | P7-CUE-RECHECK | Two network-denied app launches, empty cache, no auxiliary library loads or HTTP observed. |
| R-S05-2 | T-S05-2 | NOT RUN | — | Model integrity procedure | — | No approved model or downloader. |
| R-S05-3 | T-S05-3 | NOT RUN | — | Model switching procedure | — | No approved candidates or loading runtime. |

## Knowledge and search

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-K01-1 | T-K01-1 | PASS | Analysis, Assistant | CursorTests, App/window.py | P7-RECEIPTS | Reopened after abort at cursor 5. Cursor 3 then 5 after retries, one set with two source receipts. |
| R-K01-2 | T-K01-2 | PASS | Provider, AssistantPane | ScopeTests, App/scope.py | P7-RECEIPTS | Dated official listing and persisted changes, no automatic requests. |
| R-K01-3 | T-K01-3 | PASS | Assistant, PrivacyGateway | CanaryTests, canary | P7-RECEIPTS | Synthetic-only checks showed HTTP 401 without retry. |
| R-K01-4 | T-K01-4 | PASS | Provider, PrivacyGateway | GatewayTests, provider.py | P7-LEGACY | Empty key succeeded and redirect forwarded zero bytes. |
| R-K02-1 | T-K02-1 | PASS | Knowledge, Index, Library | ProvenanceTests | P6-SOURCES | One local revision changed one note, preserved history and rebuilt latest search. |
| R-K02-2 | T-K02-2 | PASS | Knowledge, Index, Library | ProvenanceTests | P6-SOURCES | A mismatched unit and revision rolled back. |
| R-K02-3 | T-K02-3 | PASS | Grounded | ScopeTests, App/scope.py | P7-RECEIPTS | Invented owner and day rejected, unassigned quotation accepted. |
| R-K03-1 | T-K03-1 | PASS | Library, Index | StorageTests.searchAndNormalization | P7-LEGACY | Reopened the native index and found SQLite with recorded NLTokenizer version. |
| R-K03-2 | T-K03-2 | PASS | Library, Index | RankTests | P7-LEGACY | Three canonical documents in the application store. Two stable BM25 hits in order. |
| R-K03-3 | T-K03-3 | PASS | Library, Index | RankTests | P7-LEGACY | Full-width SQL, Han literal, quoted OR, punctuation and operator rejection after native rebuild. |
| R-K04-1 | T-K04-1 | PASS | Index, Workspace | LocalTests, local | P7-RECEIPTS | Both sessions resolved and the earlier AI citation opened offline. |
| R-K04-2 | T-K04-2 | PASS | Assistant, PrivacyGateway | ScopeTests, App/scope.py | P7-RECEIPTS | Two sessions, one authorized. No canary bytes or writer mutations. |
| R-K04-3 | T-K04-3 | PASS | Grounded, Assistant | ScopeTests, App/scope.py | P7-RECEIPTS | Unsupported quote rejected and empty answer accepted. |

## Data and privacy

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-D01-1 | T-D01-1 | PASS | Library, Migrations | GRDB probe | P0-TRANSACTIONS | Preflight WAL isolation, FK rejection and replay. |
| R-D01-2 | T-D01-2 | PASS | Library, Index, Deletion | StorageTests.atomicRollbackAndSearch | P7-LEGACY | Failed projection transaction, retry and deletion through the production store. |
| R-D01-3 | T-D01-3 | PASS | Analysis, Migrations | GRDB probe, AnalysisTests | P0-TRANSACTIONS | Preflight artifact rollback, duplicate and stale response. |
| R-D02-1 | T-D02-1 | NOT RUN | Capture, App/Info.plist | Preflight/Scoped/run.py | P3-CONTROLS | Build and idle launch only. Denial, revocation and recovery pending. |
| R-D02-2 | T-D02-2 | PASS | PrivacyGateway | CanaryTests, canary | P7-RECEIPTS | Compared every payload to the text-only schema and durable Apple result. |
| R-D02-3 | T-D02-3 | PASS | Provider | CanaryTests, canary | P7-RECEIPTS | One temporary credential across launches, removed and absent from scanned artifacts. |
| R-D02-4 | T-D02-4 | PASS | Deletion, Backup | GRDB probe, StorageTests.forgetAndRestore | P0-TRANSACTIONS | Preflight deletion ledger and stale-result rejection. |
| R-D03-1 | T-D03-1 | PASS | Export | StorageTests.exportRoundTrip | P4-PORTABLE | Five parsed formats, stable IDs, captions and zero audio files. |
| R-D03-2 | T-D03-2 | PASS | Backup, Deletion | StorageTests.backupUnderWrite | P4-PORTABLE | Concurrent WAL snapshot excluded outstanding writes and active grants. |
| R-D03-3 | T-D03-3 | PASS | Backup, Migrations, Index | StorageTests.rejectUnsafeArchiveAndMigrate | P4-PORTABLE | Unsafe ZIP inputs rejected, prior schema migrated and index restored. |

## Engineering

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-E01-1 | T-E01-1 | PASS | Package.swift, tools/app.sh | App/clean.sh | P6-BUILD | Both clean builds target arm64 macOS 26.0. |
| R-E01-2 | T-E01-2 | PASS | SessionController | SwitchTests, sanitizer | P7-CUE-RECHECK | Late approval after stop, no live leases or sanitizer warnings. |
| R-E01-3 | T-E01-3 | PASS | Package.swift, Package.resolved | App/clean.sh | P6-BUILD | One pinned MIT dependency with license bundled. |
| R-E02-1 | T-E02-1 | PASS | Benchmarks/corpus.py | Benchmarks/check.py | P0-CORPUS | Rejected invalid license, permission, digest and group overlap. |
| R-E02-2 | T-E02-2 | PASS | Benchmarks/score.py | Benchmarks/check.py | P0-CORPUS | Reference fault fixture, four groups, 10,000 seeded resamples. |
| R-E02-3 | T-E02-3 | PASS | tools/gates.py | tools/test_gates.py | P0-GATES | Every missing, failed or unrun gate blocked the fixture release. |
| R-E03-1 | T-E03-1 | PASS | Resources, Assistant, SessionController | DiskTests | P7-RECEIPTS | Actual file pipeline with memory warning and injected 128 MiB free space. One gap, incomplete session and no restart. |
| R-E03-2 | T-E03-2 | PASS | Capture, AudioEpoch | MeasuredTests | P6-WATCH | Eight accepted, four rejected, producer completed before consumer. |
| R-E03-3 | T-E03-3 | PASS | Resources, Workspace | CanaryTests, canary | P7-RECEIPTS | Two local diagnostics contained no canaries. No unsolicited requests at test receivers. |
| R-E04-1 | T-E04-1 | PASS | tools/app.sh | replay | P7-REPLAY | Fresh builds and idle launches in milestone order, no phase acceptance implied. |
| R-E04-2 | T-E04-2 | PASS | tools/state.py | test_protocol | P7-RECOVERY | Exited at append and rename boundaries, rejected competing writer and preserved damaged input. |
| R-E04-3 | T-E04-3 | PASS | tools/state.py | tools/test_state.py | P7-RECOVERY | Commit recovered once and tampered evidence refused. |
| R-E04-4 | T-E04-4 | PASS | tools/state.py | tools/test_protocol.py | P7-RECOVERY | CLI rejected a fourth worker and overlapping scopes. Peak 3 delegated workers. |

## Release review

Consult the [gate inventory](../acceptance/gates.json) for current decisions. These are the closest checks and the evidence still needed for the current branch.

| Gate | Implementation and check | Related run | Evidence still needed |
|---|---|---|---|
| G01 | Package.swift, tools/app.sh, App/package-check.sh | P7-REBUILD | Clean debug and optimized developer ZIP, installed signature and tamper rejection. |
| G02 | SessionController, Recorder, Exercise | P3-UI | Authorized live L120 with physical shortcuts and microphone restoration. |
| G03 | AudioEpoch, Workspace, Preflight/SDK/offline.py | P1-NATIVE | Disconnected no-key run from capture through restore. |
| G04 | AudioEpoch, Evaluate, Benchmarks/score.py | P6-SAMPLE | Representative held-out groups, annotated timing and accuracy review. |
| G05 | Grounded, Assistant, WorkflowTests | P5-APP | Approved real inference and human review of support and scope. |
| G06 | Index, ChallengeTests | P6-RANK | Synthetic mixed, ambiguous and paraphrase misses. Human relevance and cold cache missing. |
| G07 | Capture, PrivacyGateway, Deletion, GatewayTests | P5-APP | TCC transitions and combined credential, egress and deletion tests. |
| G08 | Backup, StageRecovery, App/archive.py | P6-FAULT, P6-STAGES | Four kill points verified. Live crash and device faults pending. |
| G09 | LatencyTrace, Benchmarks/lazy.py | P6-TIMING, P6-LAZY | Cold draw over budget. Occlusion prevented a verified visible timestamp. Live and system costs remain open. |
| G10 | App/Endurance, tools/endurance.py | P6-TIERS, P6-RUN | Live hardware 24 h and applicable 72 h tests pending. |
| G11 | tools/audit.py, tools/review.py | P7-REBIND, P7-INDEX | See remaining rows above and gaps.tsv. |
| G12 | tools/app.sh, tools/smoke.sh | P7-REBUILD | Distribution signing, notarization and independent clean installation. |
