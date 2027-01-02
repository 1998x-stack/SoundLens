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

## Follow-up native observations

The [synchronized global trial](../../evidence/P0-TAP.json) ran
`Preflight/SDK/live.sh --global-tone` after confirmation of a safe environment.
The microphone remained off. Setup took 2.175775459 seconds. The two-second
window delivered 197 buffers, 197 nonzero, totaling 806,912 first-buffer
bytes. The output child reported playback after the trigger. The [report](../../Preflight/SDK/global-synced.txt)
and source digests are retained. This demonstrates delivery under the
observed grant. It does not identify the content of a global mix.

The [physical shortcut trial](shortcut-delivery.json) timed out before the
user was ready, then delivered the matching Control-Option-Shift-9 event
during a second window. Both runs unregistered the shortcut and removed
the handler. The [internal event test](../../evidence/P0-KEY.json) is
separate. Neither verifies customizable preference persistence or VoiceOver.

The [SDK comparison](../../evidence/P0-DEPLOY.json) checks linked arm64
binaries for SDKs 26.5 and 27.3 with minimum OS 26.0. All execution took
place on macOS 27.4. The [file converter check](../../evidence/P0-CONVERTER.json)
also exercised synthetic speech on this host. [IPv4 and IPv6 routes](../../evidence/P0-OFFLINE-CHECK.json)
were reachable. The offline runner refused to claim offline evidence.

The [native storage checks](../../evidence/P0-TRANSACTIONS.json) produced
matching observations with both SDKs. The WAL reader counts were 1, 1 and 2
before the write, inside the old snapshot and on a new read. Faults after
artifact insertion and before commit left zero partial results. The successful
retry advanced the cursor once to 20. A response accepted in a positive
control was rejected after deletion and on the restored copy. The independent
thought survived. Search tests used synthetic rows only. The [audit](../../evidence/P0-NATIVE-CASES.json)
now checks each reported observation against a single successful command.

## P0-HOST

Start bfbf9f36e91fa48a062af2feaea079b958f65448 matched the fetched branch.
Fresh clone with no local journal. On arm64 16 GiB, 129 GiB free at audit,
full Xcode 27.3 now builds the pinned MIT GRDB with default SwiftBuild.
Run `bash tools/host.sh` for toolchain, migration, FTS, synthetic streaming
and scale checks. Both host routes reachable. CLI microphone authorization
undetermined, AX untrusted. App grants are separate. No TCC resets.
The public repository already tracks an interview JSON. A limited pattern
scan found no common token formats but cannot establish redaction. Exclude
it from app resources, artifacts and future exports. Preserve history.

## P0-WATCH, P0-CORPUS and P1-NATIVE

Launchd supervised PID 32505 and child 32510. A concurrent worker failed
to acquire the lock. The disposable million-unit job finished on the first
attempt. See evidence/P0-WATCH.json. This worker runs queued checks only.

The public speech test uses the manifest in Benchmarks/README.md. Limiting
LibriSpeech ranges to two concurrent HTTPS requests and two retries resolved
a download failure. A second clean materialization reproduced the hash.
The paired failure is injected into the scorer only, never substituted for
measured recognition. No audio or hypotheses enter Git.

First file pipeline trial (debug, realtime, Apple installed en-US and zh-CN,
arm64 macOS 27.4) produced 22/22 held-out nonzero waveforms, partials, durable
text and first-unit BM25 hits. 30 finals. Wall start through first partial
including setup P95 4.052 s. No UI latency inference. This exploratory run
preceded the final stop guard. Re-score with the frozen input digest and
repeat on the committed app before drawing performance conclusions.

P2-REPLAY (6c38f4f) adds a retained CAF to second-session Apple ASR replay,
then reopens the library and verifies that only opt-in audio remains. The
first workspace build lacked the Core import. Fixed before the 19-test run.
P3-CONTROLS checks the selected-process launcher without asking for capture.
The live timeout is recorded in GOTCHAS. Shortcut stress uses a seeded stream
of 20,000 press and release events, separate from physical shortcut delivery.

P4-PORTABLE b25dba5 measures synthetic lexical pairs with 200 queries over
1,000 rows per trial. See evidence/P4-PORTABLE.json. This cannot estimate
human relevance. P3-UI fd85e0d recorded partials at 2.062, 2.028 and 2.539
seconds through UI projection on one development clip. See GOTCHAS for
the separate cold outlier. RSS is ru_maxrss of each app process.

P5-JOBS 21ba4ab injects rollback and reopens the WAL before retry. Two
commits for distinct sources do not prove a batched cursor case.
P5-APP 600cd53 exercises the app model against a disposable HTTP service.
App/loopback.py enables the workflow skipped during generic Swift tests.
It made exactly three requests. A separate disposable Keychain credential
survived a process restart, was refused forwarding and removed.
The models table at https://api-docs.deepseek.com/quick_start/pricing
listed deepseek-flash on 2027-01-02 local time. No paid model was invoked.

## P6 engineering trials

- P6-BUILD (92604e4) checked clean debug and optimized installs with Swift 6,
  Xcode 27.3 and the exact GRDB lock. No macOS 26 runtime was involved.
- P6-FAULT (933749f) killed the writer after staging a second chunk but
  before SQL commit. Two new processes saw one and then zero repairs, a single
  gap and no uncommitted search hit. SQLITE_FULL occurred at 93 pages.
- P6-SOURCES (59afc31) rejected a stale final and a mismatched revision.
  P6-EDIT (1436e0d) also exercises the workspace adapter and local note history.
- P6-AIQA (cc9f529) resolved one session without thought canary transmission,
  rejected a fabricated price and owner, and checked stable deltas. The
  dated provider table lists deepseek-flash. Seven synthetic local requests.
- P6-LONG (cc08f7a) uses a 3.505 s English development clip padded with
  silence to 5 s and repeated 720 times. It produced 719 final units across
  all 60 input minutes. Wall time 37.60 s, peak process RSS 21,790,720 bytes.
  This is an accelerated throughput observation. Final count is not a
  per-utterance accuracy check. Run `bash App/long.sh 3600 fast`.

P6-HOUR (d1609b6) is the [one-hour result](ENDURANCE.md). P6-SAFETY
(5488a46) verifies stop precedence under Thread Sanitizer and 80,000
owned file frames over pause and resume. P6-RANGE (8bd5390) exercises
a 2–4 s authorization entirely inside one segment plus transactional
intent events. P6-AUDIOQA (a829992) measured exact PCM agreement on
124,800 samples, 8 accepted and 4 rejected buffers under a stall, muted
playback on only one of two citations and expiry on a rejected ASR commit.
P6-PRIVACY (15cd90c) used 4 process launches and inspected 28 files,
15 exports and 4 HTTP request bodies. It observed no credential leaks
or unauthorized canary bytes within those fixtures.

P7-VERIFY (5e5d68b) reran the 27 portable checks, 17 SQL checks, million-row
test, Swift suites, opt-in loopback fixtures, crash worker, clean builds
and three optimized launches. The four opt-in tests marked skipped by the
default Swift command run through App/loopback.py, App/range.py, App/scope.py
and App/canary.py. See [the delivery report](DELIVERY.md).

P7-JOURNAL (b293f4e) stopped two child processes at durable append and before
checkpoint replacement. Reconciliation reached sequences 5 and 8 without
duplicate work. A competing writer failed to enter, and truncation preserved
the damaged bytes. P7-LOCAL (0d90617) ran the production store under a verified
App Sandbox signature without client or server entitlements. Search opened
both sources. Existing AI text remained available after grant revocation.
No claim about disconnected Apple service behavior follows from this test.

## Final independent checks

- e0d1cbe builds seven historical snapshots with the same lock and verifies
  idle launch with an isolated bundle identifier. Use `python3.12 App/replay.py`.
- 53a77b2 compares 100 ms with 50 ms file scheduling in six alternating pairs.
  See `python3.12 Benchmarks/latency.py` and the paired measurements in
  [delivery](DELIVERY.md). Retained 100 ms. No statistical significance claim.
- b84fe8c verifies the handler's repeat latch and the actual coordinator
  on a disposable file. It checks suspension before delayed permission success
  and stale events across eight source epochs. Use `python3.12 App/commands.py`.
- 5e1e711 inspects offscreen SwiftUI text with Vision across two test process
  launches. Use `python3.12 App/views.py`. The test uses an artificial archive
  derivative. The live validator would reject that amount change.
