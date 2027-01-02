# Engineering gotchas

Use the Task-ID trailer to resolve the associated commit with
`git log --format=%H --grep='^Task-ID: TASK$'`. Keep sensitive diagnostics local.

## sqlite.closed-overlap.legacy-accepted

Spec 06 originally constrained only open rows. In SQLite 3.55.0 the
v2 fixture accepted an overlapping closed segment. Run
`python3 Preflight/SQL/test_storage.py Storage.test_full_migrations_and_legacy_regression`.
The third migration rejects conflicting history and rolls back without
deleting it. Fix the source data before retrying. Commit 9e36ec6 adds
[portable tests](../../evidence/P0-SQL.json). fd3dc2c reproduces the
upgrade rollback under GRDB. The same migration blocks session deletion
while independent thoughts still need their session shell.

## swiftpm.swiftbuild.property-list

On this Command Line Tools installation, `swift build --package-path Preflight/GRDB`
reported “Unknown error parsing property list” during build system startup.
Dependency resolution succeeded. The same lock builds with
`Preflight/GRDB/run.sh` using the explicitly selected deprecated native
build system. [fd3dc2c](../../evidence/P0-GRDB.json) verifies the workaround.
The underlying SwiftBuild problem remains unresolved pending full Xcode.

## sdk.codesign.entitlements-format

The local codesign text display of entitlements was not a plist and
plistlib raised InvalidFileException. Request XML explicitly and compare
the decoded entitlements. Run `python3 Preflight/SDK/run.py` on the tested
host. [401ea56](../../evidence/P0-SDK.json) verifies the sandbox probe.
This does not establish distribution entitlements.

## speech.converter.end-of-file

Both local test voices failed with NSOSStatusErrorDomain -39 when the
converter asked for more frames than remained. Installed locales alone
could not prevent this failure. Limit the final read to remaining frames
and explicitly signal end of stream. Run `python3 Preflight/SDK/run.py`.
[d596ef0](../../evidence/P0-STREAM.json) verifies progressive results and
finalization for both synthetic fixtures.

## audio.tap.silent-global

A successful Core Audio start did not prove nonzero delivery. The initial
spoken-count attempt did not establish active rendering. The PID-scoped
fixture waits for the child's player clock to advance before opening a tap.
An initial lifetime check failed even with signal. Keeping the child alive
but muted during teardown repaired that check in cf41bd2. Global capture
remained inconclusive in 19e9939. See [observations](EXPERIMENTS.md) and
the authorized commands in [the probe guide](../../Preflight/SDK/README.md).
Do not attribute global silence to any single cause or retry automatically.

## journal.interrupted-evidence-write

A crash between writing the evidence and appending VERIFIED left no
recorded checksum for a retry. Preserve a local copy first and recognize
only identical interrupted writes. Revalidate from scratch. Unknown files
remain untouched. [072cb7e](../../evidence/P0-RECOVERY.json) tests that
boundary and dirty worktree protection with
`python3 -m unittest -v tools.test_state`. A competing journal process
receives a lock error. Wait for the owner to finish and replay status.

### audio.tap.fixture-start-before-io

The global test in 19e9939 could exhaust its audible fixture during setup.
Starting a child before creating the aggregate did not synchronize actual
playback with capture. d17b787 arms a muted child and triggers it only after
AudioDeviceStart succeeds. 4fedf74 records nonzero delivery. The earlier
zero buffers alone cannot establish their cause. Run
`python3 -m unittest Preflight.SDK.test_tap` for the report checker. Hardware
reproduction requires a safe environment and the explicit live procedure.

## swift.sdk.linker-version-mismatch

With the system SDK at 27.3, an explicit Swift frontend -sdk path pointing
to 26.5 still yielded a binary reporting SDK 27.3. Select the SDK through
xcrun for the entire build and inspect the Mach-O load command. e56d59d
adds `Preflight/SDK/compatibility.sh macosx26.5`. The Swift 6.4.4 compiler
also warned on a mutable captured file-read error under SDK 26.5. Capturing
a local noncopyable Mutex failed code generation even after type checking.
c8d9df5 uses a synchronized error slot only on the file conversion worker.
Keep synchronization out of capture callbacks. Both SDK builds now compile.

## audit.python.zip-strict

System Python 3.9 rejects zip(strict=True). Use Python 3.12 for
`tools/audit.py --matrix` and regression checks (P0-HOST). No Python
runtime in the app. Full Xcode also resolves the previous SwiftBuild
initialization failure on this host.

## build.incremental-stat-cache

On SDK 27.3 several concurrent SwiftBuild invocations in the package
queued behind a stalled clang-stat-cache. Isolate the native SwiftPM
scratch directory and serialize builds. The explicit native builder is
deprecated. Recheck default SwiftBuild before it is removed. The SwiftPM
executable is already ad hoc signed. Packaging must replace that signature
on the staged copy after installing resources. Regression P1-NATIVE runs
`bash App/verify.sh`, including signature verification and Launch Services.

## tap.scoped-acquisition-timeout

P3-CONTROLS. The P1 AudioEpoch selected-process check launched the muted child
but timed out at 14 s before triggering playback. An earlier bundle under
the hidden state directory failed to launch (-10810). Use the system temporary
directory and verify idle launch separately. No TCC grant, denial or signal
can be inferred. To reproduce with an authorized interactive tester use
`python3.12 Preflight/Scoped/run.py --scoped-tone` in a safe environment.
The manual runner now allows 100 s, keeps output local and never requests
microphone or global capture. Routine verification only builds and runs idle.

## restore.stale-url-metadata

After a path was replaced with a symlink, Foundation's URL still held its
prior resource values. P4-PORTABLE b25dba5 uses O_NOFOLLOW and O_NONBLOCK
and checks the actual descriptor with fstat. Run rejectUnsafeArchiveAndMigrate.
Invalid archives must leave live content intact.

## provider.ipv6-loopback

Swift 6.4.4 URL.host returned ::1 and URLComponents.host returned [::1].
Testing one accessor's formatting as the other's failed strictEndpoints.
P5-APP 600cd53 checks the full URL and retains exact host validation.
The standalone Swift test also needed a Sendable async callback.
Run App/verify.sh and Tests/IntelligenceTests/provider.py.

## ui.fixture-open

Opening a repository path from the app blocked in FileHandle. App/exercise.sh
now copies the licensed clip into its temporary test folder. The first trial
still took 38.914 s to partial, with a sample inside AVAudioFile initialization.
Two more took 2.153 and 2.032 s. Cold latency remains unresolved. A 100 s
watchdog allows startup diagnostics. The 2 s target remains unchanged.

## pressure.unactivated-dispatch-source

Constructing Resources in a unit test without starting the monitor caused
a signal 5 on teardown. P6-RESOURCE (9eb03ec) creates and activates the
source together in start(). The resourceHysteresis test now runs without a
system monitor and rejects stale recovery events. Actual device pressure
still needs controlled hardware testing.

## consent.stop-during-microphone-preflight

A stop issued while authorization was suspended could wait on the prompt.
P6-SAFETY (5488a46) invalidates the pending request ID immediately, closes
the prior epoch and ignores the late permission reply. Run
`bash App/sanitizer.sh`. The first build was interrupted before testing,
so the subsequent successful sanitizer run is the evidence.

## tests.synthetic-provider-prompt

P6-PRIVACY (15cd90c) first rejected the test request. The assertion was
prepending the analysis instruction to the synthetic check. The two paths
have distinct system messages. Compare the exact schema for each. Run
`python3.12 App/canary.py` for request, redirect, Keychain and restore checks.

## recording.start-fixture-missing

After file ownership checks moved ahead of the first transaction, the old
stopDuringStart fixture used a missing file and expected eight sessions.
It no longer reached the race. P6-START verifies zero sessions for missing
media and exercises eight stops with a real local speech file. Run
`swift test --build-system native --scratch-path .build/work --filter SessionTests`.

## smoke.single-instance-routing

After the optimized app was left running, opening a second copy under the
same bundle ID sent the launch to the first process. Standard output could
not be redirected. App/replay.py first builds the archived product unchanged,
then isolates only the smoke copy's bundle identifier and ad hoc signature.
This avoids touching the active user's library. Use the ordinary, unchanged
bundle smoke with other copies closed to verify delivery identity.

## views.hosting-label-visibility

A hidden NSHostingView exposed no useful accessibility children to this
in-process test. Window-level labels were insufficient to prove a rendered
amount. P7-VIEWS (5e1e711) renders only the fixture's SwiftUI detail view
offscreen, reads it locally through Vision and compares it with the selected
row. This test cannot establish VoiceOver or physical keyboard support.
