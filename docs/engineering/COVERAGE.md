# MVP requirement and release evidence

At `ffb5049`, **20 of 92 cases have scoped PASS records**. The remaining 72 are NOT RUN in the [result index](../acceptance/results.json). All 12 release gates still need review. Regenerate the authoritative case list with `python3.12 tools/audit.py --matrix` and check release decisions with `python3.12 tools/gates.py`.

The case results are frozen at the revision above. P6-RESOURCE and P6-FAULT are subsequent engineering checks listed for follow-up. They do not change this snapshot.

Read each row with its [fixture and assertions](../acceptance/cases.tsv). A run beside NOT RUN covers related behavior only. PASS covers the named fixture. In particular, P0-TRANSACTIONS uses the preflight store, P0-CORPUS checks evaluation tooling and P5-APP uses a local fixture server. None establishes release readiness. A dash indicates no applicable run or implementation. L120 is the [two-hour live procedure](../acceptance/README.md).

## File lookup

Swift names omit the directory and `.swift`. Test methods appear after the file name. Each run ID resolves to `evidence/<ID>.json`. Each PASS report is in `docs/acceptance/reports/<test>.json`.

- `Sources/Audio/` — AudioEpoch, Capture, Chunks, Streaming
- `Sources/Core/` — AudioFiles, Intent, Media, SessionController
- `Sources/Evaluate/` — Evaluate
- `Sources/Intelligence/` — Grounded, PrivacyGateway, Provider
- `Sources/SoundLens/` — Assistant, AssistantPane, Exercise, HotKeys, Recorder, Resources, SoundLens, Workspace
- `Sources/Storage/` — Analysis, Backup, Deletion, Export, Index, Library, Migrations
- `Tests/AudioTests/` — AudioTests
- `Tests/CoreTests/` — MediaTests, SessionTests
- `Tests/IntelligenceTests/` — GatewayTests, GroundedTests, ResourceTests, WorkflowTests
- `Tests/StorageTests/` — AnalysisTests, FaultTests, Retrieval, StorageTests

The native build and launch runners are `tools/app.sh`, `tools/smoke.sh` and `App/verify.sh`. The UI exercise uses `App/exercise.sh`. The file pipeline uses `App/file-test.sh`. Provider tests run via `Tests/IntelligenceTests/provider.py` and `App/loopback.py`. The historical GRDB probe runs via `Preflight/GRDB/run.sh`.


## Product

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-P01-1 | T-P01-1 | NOT RUN | AudioEpoch, Recorder | Exercise | P3-UI | Disconnected 60 s live lecture and egress trace. |
| R-P01-2 | T-P01-2 | NOT RUN | Library, Export | StorageTests.exportRoundTrip | P4-PORTABLE | Reopen and resolve both timed citations. |
| R-P01-3 | T-P01-3 | NOT RUN | Index | WorkflowTests | P5-APP | Two-session offline lookup and zero network calls. |
| R-P02-1 | T-P02-1 | NOT RUN | SessionController, Workspace | Exercise | P3-UI | Ten-minute bilingual bookmark and source navigation. |
| R-P02-2 | T-P02-2 | NOT RUN | AudioEpoch | Evaluate | P1-NATIVE | Three authorized live scenarios. |
| R-P03-1 | T-P03-1 | NOT RUN | SessionController, Library, Index | Exercise | P3-UI | L120 offline, relaunch, export and restore. |
| R-P03-2 | T-P03-2 | NOT RUN | AssistantPane, Provider | GatewayTests, WorkflowTests | P5-APP | Authorized remote provider over a recording lifecycle. |
| R-P03-3 | T-P03-3 | NOT RUN | Assistant, PrivacyGateway | WorkflowTests | P5-APP | Single-unit and session scope only. Test bounded segment and time selection. |
| R-P04-1 | T-P04-1 | NOT RUN | SoundLens, Recorder | tools/smoke.sh | P3-UI | Cancel and start with microphone already authorized. |
| R-P04-2 | T-P04-2 | NOT RUN | SessionController, Library | Exercise | P3-UI | L120 with six live thoughts and four segments. |
| R-P04-3 | T-P04-3 | NOT RUN | SessionController, Library | Exercise | P3-UI | File kept one source. Instrument live frame continuity. |
| R-P05-1 | T-P05-1 | PASS | Library, Deletion, Index | StorageTests.forgetAndRestore | P4-PORTABLE | Independent thought remained searchable at its timestamp. |
| R-P05-2 | T-P05-2 | NOT RUN | SessionController, Capture | AudioTests.generationIsolation | P3-CONTROLS | Deny and grant microphone during real external playback. |
| R-P06-1 | T-P06-1 | NOT RUN | SessionController, Chunks | L120 | — | 8 h and 24 h frame reconciliation. |
| R-P06-2 | T-P06-2 | NOT RUN | AudioEpoch, Evaluate | Benchmarks/score.py | P1-NATIVE | Small public sample. Broader clean, general and mixed cohorts needed. |
| R-P06-3 | T-P06-3 | NOT RUN | PrivacyGateway, Deletion | GatewayTests, AnalysisTests | P5-APP, P5-JOBS | Combine canaries across dispatch, restore and diagnostics. |

## User interface

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-U01-1 | T-U01-1 | NOT RUN | SoundLens, Recorder, Workspace | Exercise | P3-UI | Exercise all display modes within one live session. |
| R-U01-2 | T-U01-2 | NOT RUN | Recorder, Workspace | tools/smoke.sh | P3-UI | VoiceOver, keyboard, reduced motion and transparency. |
| R-U02-1 | T-U02-1 | NOT RUN | SoundLens | tools/smoke.sh | P3-UI | Non-key launch observed. Verify TextEdit caret during hotkey use. |
| R-U02-2 | T-U02-2 | NOT RUN | SoundLens, SessionController | Exercise | P3-UI | 30 s hidden with live menu status and no lost frames. |
| R-U02-3 | T-U02-3 | NOT RUN | SoundLens | Manual display removal | — | Physical secondary-display removal with live capture. |
| R-U03-1 | T-U03-1 | PASS | SessionController, Library | SessionTests.finalAndPartial | P3-UI | Stable A plus revised BC, duplicate final and late partial. |
| R-U03-2 | T-U03-2 | NOT RUN | Workspace, Library | AnalysisTests.rawAndRevisions | P5-JOBS | Switch raw and derived views after relaunch. |
| R-U03-3 | T-U03-3 | NOT RUN | Workspace, Library | StorageTests.interruptedThought | P4-PORTABLE | Verify labels and unknown speaker. No speaker overlay. |
| R-U04-1 | T-U04-1 | NOT RUN | HotKeys, Workspace | Preflight/SDK/shortcut.sh | P0-KEY | Occupied binding, relaunch and actual custom delivery. |
| R-U04-2 | T-U04-2 | NOT RUN | HotKeys, Intent | SessionTests.randomizedRepeatedKeys, Exercise | P3-CONTROLS, P3-UI | Physical repeat and second press during live recording. |
| R-U04-3 | T-U04-3 | NOT RUN | SoundLens, SessionController | SessionTests.stopDuringStart | P3-UI | Cancel and confirm stop during active thought. |
| R-U05-1 | T-U05-1 | NOT RUN | Assistant, Analysis | WorkflowTests | P5-APP | Observe partial B excluded until committed after A. |
| R-U05-2 | T-U05-2 | NOT RUN | Assistant, SessionController | WorkflowTests | P5-APP | Exercise segment, thought, manual and stop triggers. |
| R-U05-3 | T-U05-3 | PASS | PrivacyGateway | GatewayTests, provider.py | P5-APP | Loopback thought canary sent only with separate grant. |
| R-U06-1 | T-U06-1 | NOT RUN | Workspace, Index | Exercise | P3-UI | Offline selection across two segments and a thought. |
| R-U06-2 | T-U06-2 | NOT RUN | Index, Assistant | WorkflowTests | P5-APP | Disconnected search across raw, thought and earlier AI item. |
| R-U06-3 | T-U06-3 | NOT RUN | Workspace, AudioFiles | SessionTests.retainedReplay | P2-REPLAY | Check citation playback controls for both policies. |

## Audio

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-A01-1 | T-A01-1 | NOT RUN | SessionController, Capture | AudioTests.generationIsolation | P3-CONTROLS | 1,000 hardware switches and delayed buffers. |
| R-A01-2 | T-A01-2 | NOT RUN | Media, SessionController | MediaTests.ownedPauseOnly | P6-RESOURCE | Local player tested. Exercise full thought transitions and live exclusion. |
| R-A01-3 | T-A01-3 | NOT RUN | SessionController, Library | StorageTests.segmentAndSourceBoundary | P4-PORTABLE | Ten-second live microphone interval with gap timestamps. |
| R-A02-1 | T-A02-1 | NOT RUN | Capture, Chunks, Streaming | AudioTests.interleavedStereo | P3-CONTROLS | Compare end-to-end digital input and writer PCM digests. |
| R-A02-2 | T-A02-2 | NOT RUN | AudioEpoch, Chunks | AudioTests.durableChunks | P3-CONTROLS | No VAD gate. Check soft speech through both consumers. |
| R-A02-3 | T-A02-3 | NOT RUN | Capture | Manual microphone check | — | No enhancement enabled. Verify live microphone without reference. |
| R-A03-1 | T-A03-1 | NOT RUN | Chunks, AudioFiles, Library | FaultTests, App/fault.py | P6-FAULT | Review sealed and staged chunks across two restarts after SIGKILL. |
| R-A03-2 | T-A03-2 | NOT RUN | SessionController, AudioFiles | SessionTests.retainedReplay, Exercise | P2-REPLAY, P3-UI | Inject reader delay and speaker failure before cleanup. |
| R-A03-3 | T-A03-3 | NOT RUN | AudioFiles | SessionTests.expiryAndRecovery | P2-REPLAY | Clock tested on a directory. Exercise failed ASR chunk and visible expiry. |
| R-A04-1 | T-A04-1 | NOT RUN | SessionController, AudioEpoch | SessionTests.stopDuringStart | P3-UI | Suspend microphone acquisition during thought switch. |
| R-A04-2 | T-A04-2 | NOT RUN | SessionController, Capture | AudioTests.generationIsolation | P3-CONTROLS | Inject stale completion as well as frame into coordinator. |
| R-A04-3 | T-A04-3 | NOT RUN | Capture | AudioTests.concurrentOwnership | P3-CONTROLS | Profile allocations, blocking and I/O in live callback. |

## Speech

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-S01-1 | T-S01-1 | NOT RUN | AudioEpoch, Streaming | AudioTests.nativeStreaming, Evaluate | P1-NATIVE | Repeat with host disconnected and inspect network activity. |
| R-S01-2 | T-S01-2 | NOT RUN | — | Paired corpus procedure | — | No approved auxiliary model, runtime or paired evidence. |
| R-S02-1 | T-S02-1 | NOT RUN | AudioEpoch, SessionController | Evaluate, SessionTests.finalAndPartial | P1-NATIVE, P3-UI | Replay one real Apple final twice in the same run. |
| R-S02-2 | T-S02-2 | NOT RUN | Library, Migrations | StorageTests.segmentAndSourceBoundary | P4-PORTABLE | Late external final and cross-epoch candidate at 5 s. |
| R-S03-1 | T-S03-1 | NOT RUN | AudioEpoch | Evaluate | P1-NATIVE | Speaker processing absent. Paired failure injection pending. |
| R-S03-2 | T-S03-2 | NOT RUN | Library, Export | StorageTests.exportRoundTrip | P4-PORTABLE | Verify explicit null speaker and source after JSON round trip. |
| R-S04-1 | T-S04-1 | PASS | Library, Migrations | StorageTests.immutableFinalAndReplay | P4-PORTABLE | Fixed final survived duplicate and overwrite attempts. |
| R-S04-2 | T-S04-2 | PASS | Analysis, Migrations | AnalysisTests.rawAndRevisions | P5-JOBS | Two linked AI revisions with model and unchanged raw text. |
| R-S05-1 | T-S05-1 | NOT RUN | AudioEpoch, Workspace | AudioTests.nativeStreaming | P1-NATIVE | No auxiliary dependency. Inspect requests and cache across two clean starts. |
| R-S05-2 | T-S05-2 | NOT RUN | — | Model integrity procedure | — | No approved model or downloader. |
| R-S05-3 | T-S05-3 | NOT RUN | — | Model switching procedure | — | No approved candidates or loading runtime. |

## Knowledge and search

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-K01-1 | T-K01-1 | NOT RUN | Analysis | AnalysisTests.rollbackReopenAndRetry | P5-JOBS | Cursor moved from 3 to 5 via two jobs. Single-result-set fixture pending. |
| R-K01-2 | T-K01-2 | NOT RUN | Provider, AssistantPane | WorkflowTests | P5-APP | Preset and local persistence checked separately. Bind dated listing and relaunch. |
| R-K01-3 | T-K01-3 | NOT RUN | Assistant, PrivacyGateway | GatewayTests, WorkflowTests | P5-APP | Verify visible credential failure with populated library. |
| R-K01-4 | T-K01-4 | PASS | Provider, PrivacyGateway | GatewayTests, provider.py | P5-APP | Empty key succeeded and redirect forwarded zero bytes. |
| R-K02-1 | T-K02-1 | NOT RUN | Analysis, Index | AnalysisTests.rawAndRevisions | P5-JOBS | Revise one of two independent knowledge items in place. |
| R-K02-2 | T-K02-2 | NOT RUN | Analysis, Migrations | AnalysisTests.leaseExpiryAndParentGuard | P5-JOBS | Explicit mismatched citation and valid source resolution. |
| R-K02-3 | T-K02-3 | NOT RUN | Grounded | GroundedTests.preserveAmountsAndActions | P5-APP | Verbatim extraction rejects invented owner. Record action-specific observations. |
| R-K03-1 | T-K03-1 | PASS | Index | GRDB probe, StorageTests.searchAndNormalization | P0-TRANSACTIONS | Preflight mixed-language hit with tokenizer version. |
| R-K03-2 | T-K03-2 | PASS | Index | GRDB probe, Retrieval | P0-TRANSACTIONS | Preflight score direction and deterministic ties. |
| R-K03-3 | T-K03-3 | PASS | Index | GRDB probe, StorageTests.searchAndNormalization | P0-TRANSACTIONS | Preflight width, quoted operator and short literal handling. |
| R-K04-1 | T-K04-1 | NOT RUN | Index, Workspace | WorkflowTests | P5-APP | Offline two-session search and follow earlier AI citation. |
| R-K04-2 | T-K04-2 | NOT RUN | Assistant, PrivacyGateway | WorkflowTests, App/loopback.py | P5-APP | Loopback isolated A. Record per-scope byte and mutation counts. |
| R-K04-3 | T-K04-3 | NOT RUN | Grounded, Assistant | GroundedTests.citationScope | P5-APP | Verify abstention in complete malicious retrieval scenario. |

## Data and privacy

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-D01-1 | T-D01-1 | PASS | Library, Migrations | GRDB probe | P0-TRANSACTIONS | Preflight WAL isolation, FK rejection and replay. |
| R-D01-2 | T-D01-2 | PASS | Library, Index | GRDB probe, StorageTests.atomicRollbackAndSearch | P0-TRANSACTIONS | Preflight atomic unit and index. Product repeat in P4-PORTABLE. |
| R-D01-3 | T-D01-3 | PASS | Analysis, Migrations | GRDB probe, AnalysisTests | P0-TRANSACTIONS | Preflight artifact rollback, duplicate and stale response. |
| R-D02-1 | T-D02-1 | NOT RUN | Capture, App/Info.plist | Preflight/Scoped/run.py | P3-CONTROLS | Build and idle launch only. Denial, revocation and recovery pending. |
| R-D02-2 | T-D02-2 | NOT RUN | PrivacyGateway | GatewayTests, App/loopback.py | P5-APP | Inspect every dispatch after actual authorized speech. |
| R-D02-3 | T-D02-3 | NOT RUN | Provider | GatewayTests, provider.py | P5-APP | Disposable Keychain and redirect checked. Scan DB, backup, exports and logs together. |
| R-D02-4 | T-D02-4 | PASS | Deletion, Backup | GRDB probe, StorageTests.forgetAndRestore | P0-TRANSACTIONS | Preflight deletion ledger and stale-result rejection. |
| R-D03-1 | T-D03-1 | PASS | Export | StorageTests.exportRoundTrip | P4-PORTABLE | Five parsed formats, stable IDs, captions and zero audio files. |
| R-D03-2 | T-D03-2 | PASS | Backup, Deletion | StorageTests.backupUnderWrite | P4-PORTABLE | Concurrent WAL snapshot excluded outstanding writes and active grants. |
| R-D03-3 | T-D03-3 | PASS | Backup, Migrations, Index | StorageTests.rejectUnsafeArchiveAndMigrate | P4-PORTABLE | Unsafe ZIP inputs rejected, prior schema migrated and index restored. |

## Engineering

| Requirement | Case | Result | Implementation | Test or procedure | Run | Verified scope or remaining gap |
|---|---|---|---|---|---|---|
| R-E01-1 | T-E01-1 | NOT RUN | Package.swift, tools/app.sh | App/verify.sh | P5-APP | Clean checkout and machine-readable compiler and binary assertions. |
| R-E01-2 | T-E01-2 | NOT RUN | SessionController | SessionTests.stopDuringStart | P3-UI | Run suspended-acquire race under sanitizer. |
| R-E01-3 | T-E01-3 | NOT RUN | Package.swift, Package.resolved | tools/app.sh | P5-APP | Record dependency graph and license inspection. |
| R-E02-1 | T-E02-1 | PASS | Benchmarks/corpus.py | Benchmarks/check.py | P0-CORPUS | Rejected invalid license, permission, digest and group overlap. |
| R-E02-2 | T-E02-2 | PASS | Benchmarks/score.py | Benchmarks/check.py | P0-CORPUS | Reference fault fixture, four groups, 10,000 seeded resamples. |
| R-E02-3 | T-E02-3 | PASS | tools/gates.py | tools/test_gates.py | P0-GATES | Every missing, failed or unrun gate blocked the fixture release. |
| R-E03-1 | T-E03-1 | NOT RUN | Resources, Assistant, SessionController | ResourceTests, FaultTests.fullWriterRollsBack | P6-RESOURCE, P6-FAULT | Inject sustained memory pressure and critical disk exhaustion. |
| R-E03-2 | T-E03-2 | NOT RUN | Capture, AudioEpoch | AudioTests.stalledConsumer | P6-RESOURCE | Eight queued and four rejected. Measure producer blocking and retain counters. |
| R-E03-3 | T-E03-3 | NOT RUN | Resources, Workspace | ResourceTests.resourceHysteresis | P6-RESOURCE | Exercise explicit export and scan for protected fields. |
| R-E04-1 | T-E04-1 | NOT RUN | tools/app.sh | App/verify.sh | P1-NATIVE, P5-APP | Replay each milestone in a clean checkout. |
| R-E04-2 | T-E04-2 | NOT RUN | tools/state.py | tools/test_state.py | P0-RECOVERY | Consolidate lock, fsync, truncation and replay observations. |
| R-E04-3 | T-E04-3 | PASS | tools/state.py | tools/test_state.py | P0-RECOVERY | Commit recovered once and tampered evidence refused. |
| R-E04-4 | T-E04-4 | NOT RUN | Coordination log | Worker collision procedure | — | Record interval overlap and attempted fourth worker rejection. |

## Release review

Consult the [gate inventory](../acceptance/gates.json) for current decisions. These are the closest checks and the evidence still needed at the revision above.

| Gate | Implementation and check | Related run | Evidence still needed |
|---|---|---|---|
| G01 | Package.swift, tools/app.sh, App/verify.sh | P5-APP | Clean locked build and repeatability. |
| G02 | SessionController, Recorder, Exercise | P3-UI | Authorized live L120 with physical shortcuts and microphone restoration. |
| G03 | AudioEpoch, Workspace, Preflight/SDK/offline.py | P1-NATIVE | Disconnected no-key run from capture through restore. |
| G04 | AudioEpoch, Evaluate, Benchmarks/score.py | P1-NATIVE | Representative held-out groups, annotated timing and accuracy review. |
| G05 | Grounded, Assistant, WorkflowTests | P5-APP | Approved real inference and human review of support and scope. |
| G06 | Index, Retrieval | P4-PORTABLE | Natural relevance judgments and cold and warm latency. Synthetic lexical pairs only. |
| G07 | Capture, PrivacyGateway, Deletion, GatewayTests | P5-APP | TCC transitions and combined credential, egress and deletion tests. |
| G08 | Chunks, Backup, StorageTests, FaultTests | P4-PORTABLE, P6-FAULT | Live crash recovery, interrupted restore and device-level disk faults. |
| G09 | Resources, Exercise, App/exercise.sh | P3-UI, P6-RESOURCE | Live latency, sustained CPU, RSS, energy and thermal baselines. |
| G10 | SessionController, L120 | — | Tiered endurance through 24 h and applicable 72 h. |
| G11 | tools/audit.py, tools/test_audit.py | P5-EVIDENCE | Complete evidence for each applicable case. |
| G12 | tools/app.sh, tools/smoke.sh | P5-APP | Distribution signing, notarization and independent clean installation. |
