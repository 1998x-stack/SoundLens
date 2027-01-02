"""G09 developer replay. Only the fixed licensed fixture reaches the app."""
import argparse
import json
import math
import os
from pathlib import Path
import platform
import random
import statistics
import subprocess
import tempfile

from corpus import ROOT, FROZEN, digest, load, require
from score import SEED, REPEATS

STAGES = ("intent session epoch assets format analyzerInit prepared started acquiring acquired "
          "buffer converting converted input partial projected main drawn panelVisible").split()


def validate(row, clip):
    times, counters = row["timestamps"], row["counters"]
    require(times["intent"] == 0, "intent missing")
    # File-only candidates may let SpeechAnalyzer prepare lazily on input.
    for chain in (STAGES, ["input", "final", "persisted", "finished"]):
        values = [times[s] for s in chain if s != "prepared" or s in times]
        require(all(math.isfinite(t) for t in values) and values == sorted(values), "invalid ordering")
    if "visible" in times:
        require(times["visible"] >= times["panelVisible"], "visible before rendering")
    require(row["gaps"] == counters["droppedBuffers"] == 0, "lost audio")
    require(counters["frames"] == round(clip["duration"] * 16000), "incomplete file")
    require(0 <= counters["queueDepth"] <= counters["queueHighWater"] <= 128, "queue out of bounds")
    require(row["wordsSHA256"] == digest(clip["reference"].lower().encode()), "word sequence changed")
    require(row["cpu"] > 0 and row["energyNJ"] >= 0 and row["peakBytes"] > 0, "resource counters")
    return dict(times, asr=times["partial"] - times["input"], drawLag=times["panelVisible"] - times["main"],
                cpu=row["cpu"], energyNJ=row["energyNJ"], peakBytes=row["peakBytes"], poll=row["poll"],
                RTF=times["finished"] / clip["duration"], throughput=clip["duration"] / times["finished"])


def summary(rows):
    result = {}
    metrics = {"input","partial","asr","poll","panelVisible","visible","drawLag","final","persisted",
               "cpu","peakBytes","energyNJ","RTF","throughput"}
    for key in sorted(metrics.intersection(*(set(r) for r in rows))):
        values = sorted(r[key] for r in rows)
        result[key] = [values[math.ceil(len(values) * p) - 1] for p in (.5, .95, .99)]
    return result


def delta(a, b):
    # Repeated runs of one session measure run-to-run variability only.
    require(len(a) == len(b) and len(a) > 0, "missing pair")
    values = [y - x for x, y in zip(a, b, strict=True)]
    rng = random.Random(SEED)
    sample = sorted(statistics.median(rng.choices(values, k=len(values))) for _ in range(REPEATS))
    return [statistics.median(values), sample[249], sample[9749]]


def trial(binary, clip):
    with tempfile.TemporaryDirectory() as temporary:
        fixture = Path(temporary) / "fixture.flac"
        fixture.write_bytes((ROOT / clip["path"]).read_bytes())
        require(digest(fixture.read_bytes()) == clip["sha256"], "changed fixture")
        run = subprocess.run([binary, "--smoke", "--exercise", "--repeat-exercise", fixture],
                             capture_output=True, timeout=220)
    require(run.returncode == 0, f"app failed exit {run.returncode}")
    rows = [json.loads(line[7:]) for line in run.stdout.splitlines() if line.startswith(b"TIMING ")]
    require(len(rows) == 2, "missing cold or warm measurement")
    return rows


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path, help="instrumented optimized .app")
    parser.add_argument("candidate", type=Path, nargs="?")
    parser.add_argument("--pairs", type=int, choices=range(1, 31), default=3)
    args = parser.parse_args()
    clip, = [r for r in load(ROOT / "manifest.jsonl")
             if r["split"] == "development" and r["id"] == "6930-75918-0000"]
    binaries = {label: app.resolve() / "Contents/MacOS/SoundLens" for label, app in
                (("baseline", args.baseline), ("candidate", args.candidate)) if app}
    hashes = {k: digest(p.read_bytes()) for k, p in binaries.items()}
    print(json.dumps(dict(os=platform.mac_ver()[0], chip=subprocess.check_output(
        ["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip(),
        manifest=FROZEN, fixture=clip["sha256"], optimizedExecutables=hashes, seed=SEED,
        model="Apple SpeechTranscriber timeIndexedProgressiveTranscription en-US", AI=False,
        pairs=args.pairs, wordCount=len(clip["reference"].split()))))
    rng = random.Random(SEED)
    results = {group: {k: [] for k in binaries} for group in ("processCold", "sameProcessWarm")}
    failures = 0
    for pair in range(args.pairs):
        order = list(binaries)
        rng.shuffle(order)
        for key in order:
            try:
                require(hashes[key] == digest(binaries[key].read_bytes()), "binary changed")
                rows = trial(binaries[key], clip)
                for group, row in zip(results, rows, strict=True):
                    print(json.dumps(dict(pair=pair, variant=key, startup=group, **row)), flush=True)
                    results[group][key].append(validate(row, clip))
            except (OSError, KeyError, ValueError, subprocess.TimeoutExpired) as exc:
                failures += 1
                print(json.dumps(dict(failed=True, pair=pair, variant=key, error=type(exc).__name__, detail=str(exc) if type(exc) == ValueError else None)))
    require(failures == 0, f"{failures} failed trials, no comparison")
    for group, variants in results.items():
        stats = {k: summary(rows) for k, rows in variants.items()}
        print(json.dumps(dict(startup=group, p50_p95_p99=stats, exactWords=True,
                              visibleSamples={k: sum("visible" in r for r in v) for k,v in variants.items()})))
        if "candidate" in variants:
            changes = {field: delta(*([r[field] for r in rows] for rows in variants.values()))
                       for field in sorted(stats["baseline"].keys() & stats["candidate"].keys())
                       if field in {"input","partial","panelVisible","visible","final","persisted",
                                    "RTF","cpu","peakBytes","energyNJ"}}
            print(json.dumps(dict(startup=group, runPairedMedian_lo95_hi95=changes, draws=REPEATS)))


if __name__ == "__main__":
    main()
