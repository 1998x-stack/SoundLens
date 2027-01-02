# Current development handoff

Branch feat/soundlens-mvp started this delivery at bfbf9f36e91fa48a062af2feaea079b958f65448.
Use Python 3.12 for all engineering commands below. System Python 3.9 lacks strict zip.
The native product and integration runs supersede the historical P0 notes.
Read README.md for the ad hoc build. Run `git status`, `python3.12 tools/state.py status`,
`python3.12 tools/worker.py status`, `python3.12 tools/gates.py --status`.
Check for VERIFIED first. Compare the staged tree and evidence hash, commit with
the journal helper, then push that task. For DONE with push pending or failed,
check remote ancestry and retry the helper. Preserve unowned edits. The evidence
trailer binds each commit's file even after branch advancement.

## Resumption order

1. P6-HOUR finished successfully. See [the endurance record](ENDURANCE.md).
   `python3.12 tools/soak.py` verifies duration, 60 minutes with finals, cleanup and gaps.
   A failed or blocked sample must never count as an hour. Build the pinned Evaluate
   product with the native builder and use `python3.12 tools/worker.py queue soak`
   on a new clean product revision to start a fresh attempt. Jobs are per SHA.
   This per-user LaunchAgent handles local regression jobs only. It cannot resume
   an agent conversation or grant OS permissions. Run `python3.12 tools/worker.py remove`
   only after pending jobs finish if decommissioning it.
2. Verify the final product with `bash App/clean.sh`, then `bash App/verify.sh`.
   Recheck the gate inventory and acceptance digests before release decisions.
3. Use the manual commands below only in an isolated and authorized test environment.
   Reproduce scoped tap with `python3.12 Preflight/Scoped/run.py --scoped-tone`.
   Do not reset TCC or alter a shared network. Run the L120 protocol in
   docs/acceptance/README.md with macOS 26 hardware, separate authorization for
   participant audio, offline conditions and operator control of permissions.
4. Collect human labels, natural queries and real provider output only with
   appropriate authorization and cost approval. Run sustained device and energy
   tests. Distribution requires an actual Developer ID identity and notarization.

# Resuming SoundLens

Use the repository root and Python 3.11+ for engineering tools. The native
product has no Python dependency. Start with `python3 tools/state.py status`
on `feat/soundlens-mvp`. Inspect Git status and the proposed next task.
The lock serializes journal operations. Use one integration owner and
disjoint work areas. Preserve unfamiliar changes, including staged files.

`.state/events.jsonl` is the local authoritative log. Each fsynced event
carries a full task snapshot and the prior digest. Other files are caches.
If verification stops on corruption, preserve the forensic copy in
`.state/runs`, compare with the last known good checkpoint and Git history
and investigate before resuming. Never truncate automatically. A fresh
clone needs a new task plan after reviewing existing trailers and evidence.

Example workflow for a new task, substituting the reviewed scope and command
before running it

```sh
python3 tools/state.py plan P0-EXAMPLE path/to/file --ids E04-2 --deps P0-JOURNAL --resume 'Run the recovery suite'
python3 tools/state.py start P0-EXAMPLE
git add -- path/to/file
python3 tools/state.py verify P0-EXAMPLE 'python3 -m unittest tools.test_state'
git diff --cached --check
git diff --cached
python3 tools/state.py commit P0-EXAMPLE 'test: cover recovery'
python3 tools/state.py push P0-EXAMPLE
```

Only run reviewed, non-sensitive commands under verify. Combined output
enters the evidence file. Check it before committing. A failing command
leaves local diagnostics in runs. Use start after repair. Three identical
failure signatures block the task. To stop explicitly use
`block TASK 'cause' --resume 'intervention and command'` or cancel with
the same arguments. Never start capture from journal recovery.

## Historical P0 handoff before bfbf9f3

Start with `python3 tools/state.py status` and inspect local blockers.
`python3 tools/preflight.py --native --million` repeats the non-capture
checks. Preserve the output in a new task if the environment changes.

1. P0-XCODE requires a full Xcode installation. The current
   `xcodebuild -version` fails because only Command Line Tools are active.
   Set DEVELOPER_DIR for the test shell to the installed Xcode developer
   directory. Retry `xcodebuild -version` and
   `swift build --package-path Preflight/GRDB --force-resolved-versions`.
   Review sandbox audio entitlements and distribution prerequisites.
2. P0-OFFLINE requires a disconnected Mac with en-US and zh-CN assets.
   Repeat `python3 Preflight/SDK/offline.py` with the host offline and record
   host network conditions. App Sandbox alone cannot prove offline
   system service behavior. Do not change networking on a shared host.
3. P0-INTERACTIVE still needs VoiceOver navigation and authorization
   denial and revocation on a test account. Physical shortcut delivery
   succeeded in the second coordinated window.
   Do not reset TCC on the user's account. Keep macOS 26 runtime,
   full install and distribution evidence distinct from SDK availability.

Global tap delivery is now confirmed by the synchronized trial. No further
live capture is part of the routine regression command. See
[the recorded observations](EXPERIMENTS.md). For SDK cross-checks run
`Preflight/SDK/compatibility.sh macosx26.5` and
`Preflight/GRDB/run.sh macosx26.5` with the named SDK installed.

P1 starts only after the applicable P0 checks have evidence. The next
vertical slice is explicit capture with a real waveform, timer, controls
and durable chunks. No release, paid inference or signing authorization
is implied by any successful probe.
