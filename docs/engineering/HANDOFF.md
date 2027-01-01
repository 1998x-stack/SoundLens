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

## Remaining P0 checks

Start with `python3 tools/state.py status` and inspect local blockers.
`python3 tools/preflight.py --native --million` repeats the non-capture
checks. Preserve the output in a new task if the environment changes.

1. P0-XCODE requires a full Xcode installation. The current
   `xcodebuild -version` fails because only Command Line Tools are active.
   Set DEVELOPER_DIR for the test shell to the installed Xcode developer
   directory. Retry `xcodebuild -version` and
   `swift build --package-path Preflight/GRDB --force-resolved-versions`.
   Review sandbox audio entitlements and distribution prerequisites.
2. P0-TAP requires verified active playback and a confirmed macOS permission
   decision. The three global probes did not establish delivery. Stop
   automatic attempts. Inspect the authorized test bundle and timing,
   then follow [the global comparison](../../Preflight/SDK/README.md)
   in a safe environment. The isolated child already demonstrated
   selected-process signal. Never open the microphone as a fallback.
3. P0-OFFLINE requires a disconnected Mac with en-US and zh-CN assets.
   Repeat `python3 Preflight/SDK/run.py` with the host offline and record
   host network conditions. App Sandbox alone cannot prove offline
   system service behavior. Do not change networking on a shared host.
4. Interactive checks still need physical shortcut delivery, VoiceOver
   navigation, authorization denial and revocation on a test account.
   Do not reset TCC on the user's account. Keep macOS 26 runtime,
   full install and distribution evidence distinct from SDK availability.

P1 starts only after the applicable P0 checks have evidence. The next
vertical slice is explicit capture with a real waveform, timer, controls
and durable chunks. No release, paid inference or signing authorization
is implied by any successful probe.
