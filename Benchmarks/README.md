# Frozen speech sample

This engineering check uses 24 publicly licensed human recordings totaling
239.345 seconds. It can detect integration failures. Its four held-out groups
are too small to certify G04, assess noise robustness or compare speakers.

Run from the repository root with Python 3.12 and curl.

```sh
python3.12 Benchmarks/corpus.py --download
python3.12 Benchmarks/corpus.py
python3.12 Benchmarks/test_metrics.py
python3.12 Benchmarks/check.py
```

The first command downloads approximately 45 MiB of public dataset bytes
via HTTPS if absent. It checks SHA-256 on the exact range inputs before
opening any archive. It reads selected members directly and never extracts
an arbitrary path. The other commands run offline. Keep all inputs,
references and predictions under the ignored directory
`.state/experiments/corpus/`. No recording or model is bundled.
`manifest.jsonl` contains a clip ID, relative path, locale, split, speaker
and session group, noise category, duration, reference, license, source,
authorization and clip hash per line. Its pinned SHA-256 is
`1afe63e69c92f19289a96d0fdc3adb54132cc04ae4fe5389603aed127ba02ddf`.

## Sources and split

- [LibriSpeech](https://www.openslr.org/12/) © 2014 Vassil Panayotov,
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  V. Panayotov, G. Chen, D. Povey and S. Khudanpur, *LibriSpeech:
  An ASR Corpus Based on Public Domain Audio Books*, ICASSP 2015.
  Select the first two test-clean files of speaker 6930 for development
  (6.82 s). Select the first four files each of 1320, 5639 and 260 in
  archive order for held-out English (112.845 s). Group each speaker's
  chapter as a session. Use the corpus text as supplied.
- [FLEURS](https://huggingface.co/datasets/google/fleurs/tree/70bb2e84b976b7e960aa89f1c648e09c59f894dd)
  by Alexis Conneau et al., *FLEURS: Few-shot Learning Evaluation of
  Universal Representations of Speech*, 2022,
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  Use the first ten distinct sentence IDs encountered in the Mandarin
  test archive with the raw reference column (119.68 s). No individual
  speaker or session ID is assumed. Hold this entire cohort out as one
  group. Recording noise is ungraded.

The recordings stay byte-identical. Reference normalization for scoring
is described below. No separate validation cohort is available. Keep this
small test set fixed for regression. Future tuning needs a disjoint,
independently labeled corpus.

## Local scoring

After the native target is available on macOS with installed en-US and
zh-CN assets, run the file pipeline with the verified manifest. The
evaluator refuses to overwrite an existing output. For a repeated run,
choose fresh filenames and use them throughout the scoring commands.

```sh
d=.state/experiments/corpus
python3.12 Benchmarks/corpus.py
swift run Evaluate "$d/manifest.jsonl" "$d/dev.jsonl" development
swift run Evaluate "$d/manifest.jsonl" "$d/predictions.jsonl" held-out
```

Supply a UTF-8 JSONL file containing exactly one object per selected ID.
A successful result has fields `id` and `text`. Optional `start` and `end`
are seconds relative to file origin. A failed result has `id` and
`"error": true` and is scored as deletion of every reference unit.
Missing, duplicate, unexpected or unmarked empty results fail the run.

```sh
d=.state/experiments/corpus
python3.12 Benchmarks/score.py "$d/dev.jsonl" --split development
python3.12 Benchmarks/score.py "$d/predictions.jsonl"
python3.12 Benchmarks/check.py "$d/predictions.jsonl"
# Only when another authorized variant has run on identical held-out clips
python3.12 Benchmarks/score.py "$d/predictions.jsonl" --candidate "$d/variant.jsonl"
```

`check.py` exercises T-E02-1 and T-E02-2. It corrupts authorization,
group and hash metadata, then injects a failed clip into a paired copy of
the supplied results. With no supplied results it exercises the evaluator
using references as the control. Only `score.py` reports recognition quality.
Neither utility prints transcripts.

Normalization uses NFKC, lowercase, straight apostrophes, individual BMP
Han characters, ASCII words with internal apostrophes and digit strings
with an optional decimal point. Other punctuation and spaces are ignored.
WER applies to English, CER to the normalized Mandarin character stream,
MER to all normalized tokens, and mixedMER to the two references containing
both Han and Latin tokens. Two clips do not represent general code-switching.
Edit ties prefer substitution, deletion, then insertion. Micro rates pool
units. Macro rates average session rates. Paired differences are candidate
minus baseline, with a seeded session bootstrap (42, 10,000 draws, 2.5th
and 97.5th percentiles). Single-group intervals are degenerate.

The fixed glossary in `score.py` has only one held-out occurrence. Numeric
fidelity counts nine literal digit tokens without converting spoken numbers.
Both compare per-clip multisets, exposing missing and extra occurrences.
Timestamps are checked against file bounds. Word alignment accuracy requires
independent reference times and remains unmeasured.

## Paired G09 file replay

Use the exact instrumented source revision below. The script builds two
optimized executables in an isolated source copy. Only the experimental
copy defers explicit analyzer preparation for files. Hardware, credentials,
network inference and the shipping source tree are untouched. Prepare the
frozen manifest first and run on an otherwise idle, unlocked Mac.

```sh
python3.12 Benchmarks/test_paired.py
python3.12 Benchmarks/lazy.py 6d3e0b3aa4187083f88eaabd5b291a8726a4312d
python3.12 Benchmarks/lazy.py 6d3e0b3aa4187083f88eaabd5b291a8726a4312d --quality
```

The first experiment runs three seeded pairs on the 3.505-second English
development clip. Each variant starts a fresh app, then replays once in
that process. Cold refers to the process, without flushing system caches.
Both trials use the original segment, bookmark, hide, reopen and search
workload. Timers start at recording intent after the two-second idle
sample. They include disk, language and analyzer preparation. The first
partial and final must have a positive range and an alphanumeric character.
The app also reports the historical 25 ms model poll separately.

The `input` mark is the first successful analyzer stream yield. The
`buffer` mark is on the writer after obtaining valid PCM. The
`panelVisible` mark requires a SwiftUI caption draw and a visible panel.
The stricter `visible` mark also requires AppKit to report the panel
unoccluded. Missing observations remain missing. Neither measures display
scanout. The S02 target concerns the first visible text. Analyzer, model
or occluded rendering times cannot establish compliance.

The summaries use nearest-rank P50, P95 and P99. With three observations,
the latter two are maxima. Intervals bootstrap paired median changes over
runs of this single session with 10,000 draws and seed 42. The frozen clip
must match all eight normalized words and exactly 56,080 frames. A failed
run prevents comparison. Resource counters cover app CPU and energy in
nanojoules over each recording, peak process RSS to date and thermal state
after completion. They exclude shared system service costs. Queue depth is
observed at enqueue, including the case of direct consumer handoff.

Paced RTF includes the deliberate file clock. The separate `--quality`
experiment removes this pacing in both copies of Evaluate. It measures
whole-process elapsed time per source duration and its reciprocal, on
the 22 held-out files. It uses the frozen scores and session bootstrap
above. It does not measure live latency or endurance. Binaries, local
build logs and any hypotheses stay in ignored `.state/experiments/lazy-*`
directories. No promotion follows from these exploratory runs alone.

## Extended evaluation

Keep the original manifest intact. From the repository root run

```sh
python3.12 Benchmarks/corpus.py --download
python3.12 Benchmarks/expanded.py --run
```

The expansion reads only the verified prefixes above. It adds the next
12 English files per held-out speaker and the next ten unique Mandarin
sentence IDs in archive order. The two development clips remain unchanged.
The frozen combined manifest has SHA-256
`3efd94c9b1b37d09df8501d2f2809f786f586a0eb4d7d78f2d293975231d2c46`.
The optimized evaluator reads all 68 held-out files without pacing.
Use `python3.12 Benchmarks/expanded.py --predictions PATH` with the local
predictions file from a prior run to score without starting ASR again.
Do not tune on this sample. Keep outputs local. FLEURS speakers are unverified
and grouped as one cohort. The four groups remain insufficient to establish
representative recognition quality.

Use `python3.12 App/lecture.py` separately for the ten-minute bilingual
bookmark fixture. It uses local synthetic narration and actual streaming
Apple transcription. The lecture is excluded from all recognition metrics.
