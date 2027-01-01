"""Local ASR scoring, never printing hypotheses or reference text."""
import argparse
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
import random
import re
import statistics
import unicodedata

from corpus import ROOT, FROZEN, load, require, digest

REPEATS = 10000
SEED = 42
# A versioned lexical policy: preserve negation, apostrophes, and decimal points.
TOKEN = re.compile(r"[\u3400-\u9fff]|\d+(?:\.\d+)?|[a-z]+(?:'[a-z]+)*")
TERMS = ("research", "science", "government", "world", "研究", "科学", "世界", "政府", "历史", "国际")


def tokens(text):
    return TOKEN.findall(unicodedata.normalize("NFKC", text).lower().replace("’", "'"))


def errors(ref, hyp):
    # Each state is edit distance and operation counts. Prefer diagonal ties.
    previous = [(i, i, 0, 0) for i in range(len(hyp) + 1)]
    for i, a in enumerate(ref, 1):
        current = [(i, 0, i, 0)]
        for j, b in enumerate(hyp, 1):
            if a == b:
                current.append(previous[j-1])
                continue
            diag, up, left = previous[j-1], previous[j], current[-1]
            cost, op, counts = min((state[0], k, state[1:]) for k, state in enumerate((diag, up, left)))
            ins, rem, sub = counts
            current.append((cost+1, ins+(op == 2), rem+(op == 1), sub+(op == 0)))
        previous = current
    _, insertions, deletions, substitutions = previous[-1]
    return Counter(units=len(ref), insertions=insertions, deletions=deletions,
                   substitutions=substitutions)


def read_outputs(rows, path):
    result = {}
    for line in path.read_bytes().splitlines():
        try:
            item = json.loads(line)
        except (ValueError, UnicodeError):
            raise ValueError("invalid prediction JSON") from None
        require(isinstance(item, dict) and item.get("id") not in result, "duplicate or invalid ID")
        failed = item.get("error", False)
        text = item.get("text", "")
        require(type(failed) is bool and isinstance(text, str) and len(text) <= 4096, "invalid prediction")
        require(failed or bool(text.strip()), "explicitly flag failed clips")
        result[item["id"]] = item
    require(set(result) == {r["id"] for r in rows}, "unmatched IDs, include failures")
    return result


def ratio(n, d):
    return n / d if d else None


def rate(counts):
    return (counts["insertions"] + counts["deletions"] + counts["substitutions"]) / counts["units"]


def measure(row, prediction):
    failed = prediction.get("error", False)
    ref = tokens(row["reference"])
    hyp = [] if failed else tokens(prediction["text"])
    require(ref, "empty normalized reference")
    result = {"MER": errors(ref, hyp)}
    if row["locale"] == "en-US":
        result["WER"] = result["MER"]
    else:
        result["CER"] = errors("".join(ref), "".join(hyp))
    result["extras"] = Counter(clips=1, failures=int(failed))
    extra = result["extras"]
    extra["mixedHanLatinClips"] = int(any(not t.isascii() for t in ref) and
                                       any("a" <= t[0] <= "z" for t in ref))
    if extra["mixedHanLatinClips"]:
        result["mixedMER"] = result["MER"]

    def terms(seq):
        raw = "".join(seq)
        return Counter({t: raw.count(t) if not t.isascii() else seq.count(t) for t in TERMS})

    def numbers(seq):
        return Counter(t for t in seq if t[0].isdigit())

    for name, occurrences in (("terms", terms), ("numbers", numbers)):
        a, b = occurrences(ref), occurrences(hyp)
        extra[name] = a.total()
        extra[name+"Matched"] = (a & b).total()
        extra[name+"Added"] = (b - a).total()
    if "start" in prediction or "end" in prediction:
        start, end = prediction.get("start"), prediction.get("end")
        require(all(type(v) in (int, float) and math.isfinite(v) for v in (start, end)), "invalid times")
        extra["timeRanges"] = 1
        extra["outOfClip"] = int(not (0 <= start < end <= row["duration"]))
    return result


def paired(groups, other):
    require(groups.keys() == other.keys(), "unpaired groups")
    pairs = [(rate(groups[g]), rate(other[g])) for g in sorted(groups)]
    delta = [b-a for a,b in pairs]
    rng = random.Random(SEED)
    samples = sorted(statistics.fmean(rng.choices(delta, k=len(delta))) for _ in range(REPEATS))
    return dict(sessions=len(pairs), delta=statistics.fmean(delta), seed=SEED,
                resamples=len(samples), interval95=[samples[249], samples[9749]])


def evaluate(rows, outputs):
    groups, extras, per_clip = defaultdict(lambda: defaultdict(Counter)), Counter(), []
    for row in rows:
        result = measure(row, outputs[row["id"]])
        per_clip.append(dict(id=row["id"], **result))
        for metric, counts in result.items():
            if metric == "extras":
                extras.update(counts)
            else:
                groups[metric][row["session"]].update(counts)
    summary = {}
    for metric, sessions in groups.items():
        counts = Counter()
        for value in sessions.values():
            counts.update(value)
        summary[metric] = dict(counts, sessions=len(sessions), micro=rate(counts),
                               macro=statistics.fmean(map(rate, sessions.values())))
    for name in ("terms", "numbers"):
        extras[name+"Recall"] = ratio(extras[name+"Matched"], extras[name])
    return groups, dict(metrics=summary, extras=extras, clips=per_clip)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--split", choices=["held-out", "development", "all"], default="held-out")
    args = parser.parse_args()
    rows = [r for r in load(ROOT / "manifest.jsonl") if args.split in ("all", r["split"])]
    groups, report = evaluate(rows, read_outputs(rows, args.baseline))
    report.update(manifestSHA256=FROZEN, split=args.split, inputSHA256=digest(args.baseline.read_bytes()))
    if args.candidate:
        alt, report["candidate"] = evaluate(rows, read_outputs(rows, args.candidate))
        report["candidateSHA256"] = digest(args.candidate.read_bytes())
        report["paired"] = {m: paired(g, alt[m]) for m,g in groups.items()}
    print(json.dumps(report, sort_keys=True))


if __name__ == "__main__":
    main()
