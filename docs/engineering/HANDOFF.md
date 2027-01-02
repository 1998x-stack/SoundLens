# Recovery checkpoint for the hardened developer build

Use `git status --short --branch`, `python3.12 tools/state.py status` and
`python3.12 tools/endurance.py status` before selecting any new work.
The release checker intentionally fails while mandatory evidence is missing.
Do not replace an active file job. Check the owner and last heartbeat,
then inspect the pinned job's state and individual attempt directories.
A second start is refused while the owner holds its lock. The old one-hour
worker is independent and must not be queued for this sequence.

The file experiment runs under a one-shot per-user LaunchAgent. Suspension,
logout, restarts or a worker crash can invalidate an attempt. After diagnosis,
`python3.12 tools/endurance.py resume` retries an incomplete tier once from
zero. Check that the pinned SHA, SDK, environment, binary and fixture match.
Retain the failed attempt and its fingerprint. No user capture is resumed.
The Mac needs a sustained active user session and sufficient free disk.
Do not prevent sleep, change host networking or trigger TCC on a shared Mac.

For verification on this host, use `bash App/final-local.sh` and
`bash App/installed.sh`. The latter launches an unchanged temporary copy
directly with a smoke library and compares the packaged resource hashes
before testing tamper detection. The older Launch Services smoke needs
other copies closed. Start the product with `bash tools/app.sh release`
and `open .build/SoundLens.app`. When an older copy is already active,
Launch Services may focus it. Finish any current session and quit the older
copy normally before checking version-specific behavior.

The next manual work is the [L120 protocol](../acceptance/README.md).
[The gap inventory](../acceptance/gaps.tsv) records the 36 initial cases.
A path in the last column points to the reviewed report. For remaining
cases collect only authorized, local artifacts. On an isolated Mac verify
both routes, run `python3.12 Preflight/SDK/disconnected.py` and
`python3.12 Preflight/SDK/offline.py` with assets installed, then complete
L120 without credentials and independently monitor egress through restore.
Neither route sampling nor a network-denied process proves host isolation.
Use a separate test account for denial, grant, revocation, physical
shortcuts, two displays and assistive technology. Use an approved provider,
human-rated relevance and source support, and an authorized test rig for
the hardware runs. No automatic billing or network changes are authorized.

Run `python3.12 -m tools.check_links` with full Git history. It checks
the commit, receipt, requirement, test, source and runner bytes for each
scoped pass. The full test suite has separate opt-in cases. Run
`bash App/legacy.sh`, `bash App/lesson.sh` and `python3.12 App/scenarios.py`
for the production store, ten-minute lesson and synthetic scenario fixtures.
The last command needs ffmpeg and ffprobe as engineering tools only.
The offline guard has a separate check-only mode. It never changes routes.

## Resuming SoundLens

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

## Tier review for replay-k8g0m_qb

The pinned file job at 1edc100 passed [one hour](../../evidence/P6-RUN.json)
and [four hours](../../evidence/P6-FOUR.json) in separate sessions.
Use `python3.12 tools/monitor_tiers.py --job replay-k8g0m_qb` for an
independent one-shot check after the continuous reviewer exits. A busy
review lock means another reviewer is active. Read its atomic
`.state/endurance/replay-k8g0m_qb/reviews/progress.json` instead.
Always compare the timestamp with the actual supervisor and its newest
heartbeat. Each review records the pinned source, executable, input hash
and counters. It cannot authorize a hardware release. Keep all stack
samples and database files private.

For a new terminal result use `python3.12 tools/tier_report.py HOURS
--job replay-k8g0m_qb --attempt ATTEMPT`. Create a distinct journal task
for reviewed evidence. Verify order, timing and startup history. Do not
skip a failed tier or treat partial progress as success.
