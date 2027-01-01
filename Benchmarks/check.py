"""Test the public manifest and paired evaluator with an explicit failure."""
import argparse
import json
from pathlib import Path

from corpus import ROOT, FROZEN, load, require, validate
from score import evaluate, paired, read_outputs


def rejects(rows):
    try:
        validate(rows, ROOT)
    except ValueError:
        return True
    return False


def report(test, observed, **details):
    print(json.dumps(dict(test=test, observed=observed, details=details), sort_keys=True))


def check(data, predictions):
    control = data[0]
    cases = [
        dict(control, license="unknown"),
        dict(control, authorization=""),
        dict(control, sha256="0" * 64),
    ]
    license_error, consent_error, hash_error = [rejects([item] + data[1:]) for item in cases]
    rows = [row for row in data if row["split"] == "held-out"]
    overlap = rejects([dict(control, speaker=rows[0]["speaker"])] + data[1:])
    overlap_session = rejects([dict(control, session=rows[0]["session"])] + data[1:])
    require(all([license_error, consent_error, hash_error, overlap, overlap_session]), "unsafe manifest accepted")
    report("T-E02-1", dict(missingPermissionRejected=license_error and consent_error,
                          overlapRejected=overlap, acceptedHashMismatches=int(not hash_error)),
           sha256=FROZEN, clips=len(data), sessionOverlapRejected=overlap_session)

    # No model quality inference. Compare the exact same ID set before and after losing a clip.
    if predictions:
        baseline = read_outputs(rows, predictions)
    else:
        baseline = {r["id"]: {"id": r["id"], "text": r["reference"]} for r in rows}
    candidate = baseline.copy()
    clip = next(i for i, value in baseline.items() if not value.get("error"))
    candidate[clip] = dict(id=clip, error=True)
    first, before = evaluate(rows, baseline)
    second, after = evaluate(rows, candidate)
    expected = {r["id"] for r in rows}
    unmatched = len(expected ^ baseline.keys()) + len(expected ^ candidate.keys())
    dropped = before["extras"]["failures"] + 1 - after["extras"]["failures"]
    require(len(after["clips"]) == len(rows) and not unmatched and not dropped, "lost a failed clip")
    counts = next(c["MER"] for c in after["clips"] if c["id"] == clip)
    require(counts["deletions"] == counts["units"], "missing deletion penalty")
    sample = paired(first["MER"], second["MER"])
    lo, hi = sample["interval95"]
    report("T-E02-2", dict(unmatchedInputs=unmatched, failuresDropped=dropped,
                           resamples=sample["resamples"], seed=sample["seed"], intervalReported=lo <= hi),
           fixture="apple-fault" if predictions else "reference-fault", sha256=FROZEN,
           paired=sample, before=before["metrics"]["MER"], after=after["metrics"]["MER"],
           failureErrors=counts, heldOut=len(rows))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("predictions", nargs="?", type=Path)
    check(load(ROOT / "manifest.jsonl"), parser.parse_args().predictions)
