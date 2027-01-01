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
