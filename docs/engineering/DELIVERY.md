# SoundLens release hardening

**INCOMPLETE_PRE_RELEASE** on the development branch. Recovery began at
`92a229ee144aac4f587368956e27f2e9d5eb0528`. Run `git rev-parse HEAD`
and `git log --reverse --oneline 92a229e..HEAD` to identify subsequent
commits. The [current matrix](COVERAGE.md) has 69 scoped passes and 23
unrun cases. No optional exclusion was used. G01 passed the local build
and package checks. Eleven gates remain unresolved. The
[gate inventory](../acceptance/gates.json) records the exact scope.

- [Clean package check](../../evidence/P7-REBUILD.json) verified ad hoc
  signatures, both ZIP round trips, bundle hashes, launch and a negative
  tamper check. Developer ID, notarization and clean independent install
  require an authorized distribution environment.
- [Native UI checks](../../evidence/P7-CUE-RECHECK.json) cover the menu,
  segmentation, caption modes, speaker labels and pressure stop. These use
  file capture, local synthetic inputs or isolated application events.
- [Archive recovery](../../evidence/P6-STAGES.json) covers interrupted
  publication and replacement. [Analysis transactions](../../evidence/P7-RECEIPTS.json)
  cover consent, invalid second citations, whole-set rollback and restart.
- [Performance](EXPERIMENTS.md) covers paired latency, licensed ASR and
  retrieval failures. The candidate stayed experimental. [Endurance](ENDURANCE.md)
  distinguishes file input and unverified hardware tests.
- [Handoff](HANDOFF.md) lists exact commands and external prerequisites.
  Build and launch using `bash tools/app.sh release` and
  `open .build/SoundLens.app`. Use only a development Mac.

The following is the historical starting report. Its counts and original
test revisions remain here for comparison.

# Baseline delivery at 92a229e

**Pre-release.** The development app starts on Apple Silicon, targets macOS 26
and ran on macOS 27.4. No distribution package, release tag or paid provider
request was made. The user's branch is `feat/soundlens-mvp` at
[1998x-stack/SoundLens](https://github.com/1998x-stack/SoundLens/tree/feat/soundlens-mvp).
The delivery started at `bfbf9f36e91fa48a062af2feaea079b958f65448`.
The checked product is in `5e5d68b07c25c85dc091775e5059b5d7b17b0ee7`.
The final documentation and verification commits follow it. Get the exact
tip and full ordered commit history with

```sh
git rev-parse HEAD
git ls-remote origin refs/heads/feat/soundlens-mvp
git log --reverse --format='%h %s' bfbf9f36e91fa48a062af2feaea079b958f65448..HEAD
```

For a fresh local development copy use

```sh
git clone --branch feat/soundlens-mvp https://github.com/1998x-stack/SoundLens.git
cd SoundLens
bash tools/app.sh release
open .build/SoundLens.app
```

For an existing checkout, close any running copy before rebuilding or
running the standard smoke tests. See [the usage guide](../../README.md)
for controls, retention and privacy. System and microphone prompts require
a person authorized to grant access. File import is the verified entry point.
The app neither installs a speech model from Hugging Face nor requires an
inference key. Speaker identity remains unknown. No assistant process is
needed to run the app.

## Decision

G01 passed on the tested product. G02 through G08 and G12 are blocked.
G09 missed the proposed first partial target and G11 lacks complete traceability.
G10 is unrun at the mandatory duration. Of 92 scoped cases, 56 passed and
36 have no qualifying run. The passes include historical fixture checks.
The complete list and remaining gaps are in [coverage](COVERAGE.md).

## What was exercised

| Evidence | Observation | Boundary |
|---|---|---|
| [P7-VERIFY](../../evidence/P7-VERIFY.json) | Fresh locked debug and optimized builds, strict signature check, six-file bundle, temporary installation and launch. 27 portable checks, 17 storage checks and one million synthetic rows. | Ad hoc signature only. Native test output lists 53 tests in ten suites. Four opt-in HTTP workflows ran separately, including two independent launches of the scope test. |
| [P7-VERIFY](../../evidence/P7-VERIFY.json) | Three optimized licensed-file runs each created two segments on one source. The recorder hid and reopened, a bookmark persisted, search succeeded and text-only audio was cleaned up. | First partial including setup took 2.522, 2.043 and 2.278 seconds. Peak app RSS ranged from 98,140,160 to 120,897,536 bytes. No live energy claim. |
| [P1-NATIVE](../../evidence/P1-NATIVE.json) | Four held-out groups, 22 files. English WER 1.23%, Mandarin CER 7.90%, mixed-script MER 10.20% on two files. Nine numeric tokens and one glossary term matched. All 22 returned ranges inside file bounds. | Earlier pipeline sample, limited lexical coverage. Scoring retained failures. No word-alignment labels or broad accuracy claim. See [corpus protocol](../../Benchmarks/README.md). |
| [P6-HOUR](../../evidence/P6-HOUR.json) | A pinned job processed one wall-clock hour, 719 final units across 60 minutes, zero reported gaps and no temporary audio remaining. | Repeated licensed speech on a file, no hardware endurance claim. |
| [P6-FAULT](../../evidence/P6-FAULT.json) and [P4-PORTABLE](../../evidence/P4-PORTABLE.json) | SIGKILL during uncommitted indexing, two restarts, SQLite page exhaustion, five export formats and rejection of invalid archives. | An unsealed tail is marked incomplete. Text backups exclude audio. Device loss and interrupted live replacement still need a test rig. |
| [P6-SAFETY](../../evidence/P6-SAFETY.json) and [P6-AUDIOQA](../../evidence/P6-AUDIOQA.json) | Thread Sanitizer found no race in three tested paths. An authorization continuation arriving after stop opened no extra lease. Across two CAF chunks, 124,800 digital samples matched. | File inputs and controlled permission timing, no hardware authorization conclusion. |
| [P6-RANGE](../../evidence/P6-RANGE.json) and [P6-PRIVACY](../../evidence/P6-PRIVACY.json) | Synthetic loopback checked session and time scope, thought authorization, redirects, deletion replay, credentials and denial of invented citations. | The provider fixture tests transport and validation. Factual quality of commercial or local language models has not been rated. |
| [P7-LOCAL](../../evidence/P7-LOCAL.json) | Two-session search resolved both originals and a prior AI item with no network entitlement in the storage process. | The host remained connected. |
| [P7-VERIFY](../../evidence/P7-VERIFY.json) | 200 synthetic lexical queries on 1,000 rows, three trials including a rebuild. Recall@10, P@5, MRR and nDCG@10 each 1.0. Query P95 2.98, 2.70 and 2.32 ms. | Exact lexical pairs only. Human judgments, cold-cache behavior and representative language remain open. |

[P7-REPLAY](../../evidence/P7-REPLAY.json) rebuilt seven historical product
commits in order and launched each with an isolated application identifier.
[P7-CONTROL](../../evidence/P7-CONTROL.json) verified 10 autorepeats, a second
press, late authorization and rejection of generation 7 callbacks during
generation 8. [P7-VIEWS](../../evidence/P7-VIEWS.json) read the native
SwiftUI detail view through on-device OCR in two isolated test processes.
It distinguished the original amount from a deliberately unsafe historical
candidate. No desktop screenshot or private text was collected.

[P7-LATENCY](../../evidence/P7-LATENCY.json) compared 100 and 50 ms file
input buffers in six alternating pairs. First-partial median was 1.589 s
versus 1.700 s. The paired median change was +48.6 ms, with +12.0 ms of
process CPU time and zero observed word errors for either interval.
The first 100 ms trial took 5.072 s to partial. This small experiment
did not justify changing the shipping interval. It measured the file
pipeline outside the full UI, so it does not close G09.

## Open work by priority

- **P0** — Confirm live capture, stop precedence and thought restoration under
  real grants, denial and revocation. The scoped tap test timed out before
  playback. No live claim follows from successful compilation. The original
  public branch already contains a conversation export. The app and new
  artifacts exclude it. Review historical exposure separately before distribution.
- **P1** — Repeat L120 disconnected on supported hardware, including macOS 26.
  Collect representative labeled ASR, retrieval and AI sets. Profile first
  partial and stable latency, CPU, memory, thermal state and energy. Complete
  hardware fault injection and endurance tiers. Do not issue a release without
  distribution credentials, notarization and independent clean-install evidence.
- **P2** — Verify keyboard delivery in the actual app, VoiceOver, reduced-motion
  behavior and multi-display migration with an authorized interactive operator.
  The separate UI automation tool lacked Accessibility and Screen Recording
  grants. The product does not request either for general keyboard monitoring.
- **P3** — Keep optional speaker and acoustic refinement disabled until approved
  candidates and paired evidence exist. Third-party media transport remains
  unsupported. Only SoundLens-owned lectures use automatic pause and resume.

See [requirements](COVERAGE.md), [release decisions](../acceptance/gates.json),
[recovery instructions](HANDOFF.md), [fault lessons](GOTCHAS.md) and
[measurements](EXPERIMENTS.md). The release checker must keep failing while
mandatory checks are open.

## Exact recovery commands

From a clean checkout, use Python 3.12, full Git history and the Apple
assets described in the README. Keep all private data under ignored paths.

```sh
git status --short --branch
python3.12 tools/state.py status
python3.12 tools/worker.py status
python3.12 Benchmarks/corpus.py --download
bash App/final.sh
bash App/sanitizer.sh
python3.12 App/local.py
python3.12 App/commands.py
python3.12 App/views.py
python3.12 Benchmarks/latency.py
python3.12 App/replay.py
python3.12 tools/audit.py --matrix
python3.12 tools/gates.py --status
python3.12 tools/gates.py
```

Only on an authorized, isolated test Mac run
`python3.12 Preflight/Scoped/run.py --scoped-tone` and the
[manual acceptance scenarios](../acceptance/README.md).
After disconnecting that test host, use `python3.12 Preflight/SDK/offline.py`
and the full application scenario. An offline SDK check alone cannot pass G03.
Keep diagnostics local. Preserve a prior local scoped result before retry.
Record actual grants, outcomes and hashes for the corresponding T IDs.
