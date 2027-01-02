"""Additional locked evaluation data from the original licensed archive prefixes."""
from collections import Counter
import json
import os
import tarfile
from pathlib import Path

from corpus import ROOT, digest, inputs, load, make_row, require, validate
from score import read_outputs, evaluate

FROZEN = '3efd94c9b1b37d09df8501d2f2809f786f586a0eb4d7d78f2d293975231d2c46'


def freeze():
    # Keep every original clip and split. Extend only the held-out speakers.
    rows = load(ROOT / "manifest.jsonl")
    inputs(ROOT, False)
    used = {row["id"] for row in rows}
    groups = Counter()
    refs, clips = {}, {}
    with tarfile.open(ROOT / "english.prefix", "r|gz") as archive:
        for item in archive:
            name = Path(item.name).name
            speaker = name.split("-")[0]
            if speaker not in {"1320", "5639", "260"} or not item.isfile():
                continue
            if name.endswith(".trans.txt"):
                for line in archive.extractfile(item).read().decode().splitlines():
                    key, text = line.split(" ", 1)
                    refs[key] = text
            elif name.endswith(".flac") and name[:-5] not in used and groups[speaker] < 12:
                clips[name[:-5]] = archive.extractfile(item).read()
                groups[speaker] += 1
            if len(clips) == 36 and clips.keys() <= refs.keys():
                break
    require(len(clips) == 36, "missing English data")
    for key, data in clips.items():
        info = int.from_bytes(data[18:26], "big")
        require(data.startswith(b"fLaC") and (info >> 44) == 16000, "unexpected FLAC")
        duration = (info & ((1 << 36) - 1)) / 16000
        session = key.rsplit("-", 1)[0]
        rel = f"LibriSpeech/test-clean/{session.replace('-', '/')}/{key}.flac"
        rows.append(make_row(ROOT, rel, data, "en-US", key.split("-")[0], session,
                             "held-out", duration, refs[key]))
    mandarin = {}
    for line in (ROOT / "mandarin.tsv").read_text().splitlines():
        ident, name, raw, _, _, frames, _ = line.split("\t")
        mandarin[name] = ident, raw, int(frames)
    seen = set()
    with tarfile.open(ROOT / "mandarin.prefix", "r|gz") as archive:
        for item in archive:
            name = Path(item.name).name
            if name not in mandarin:
                continue
            ident, raw, frames = mandarin[name]
            if ident in seen:
                continue
            seen.add(ident)
            if name[:-4] in used:
                continue
            data = archive.extractfile(item).read()
            require(data.startswith(b"RIFF") and len(data) == 58 + frames * 4 and
                    int.from_bytes(data[24:28], "little") == 16000, "unexpected FLEURS audio")
            rows.append(make_row(ROOT, f"FLEURS/{name}", data, "zh-CN", "fleurs-unknown",
                                 "fleurs-test", "held-out", frames / 16000, raw))
            if len(seen) == 20:
                break
    require(len(rows) == 70, "incomplete expansion")
    validate(rows, ROOT)
    data = "".join(json.dumps(r, sort_keys=True, ensure_ascii=False) + "\n" for r in rows).encode()
    require(digest(data) == FROZEN, "manifest mismatch " + digest(data))
    path = ROOT / "expanded.jsonl"
    if not path.exists():
        with path.open("xb") as f:
            f.write(data)
    require(path.read_bytes() == data, "changed manifest")
    return [r for r in rows if r["split"] == "held-out"]


if __name__ == "__main__":
    import argparse
    os.umask(0o077)
    p = argparse.ArgumentParser()
    choices = p.add_mutually_exclusive_group()
    choices.add_argument("--predictions", type=Path)
    choices.add_argument("--run", action="store_true")
    args = p.parse_args()
    predictions = args.predictions
    sample = freeze()
    print(json.dumps(dict(manifest=FROZEN, heldOut=len(sample), seconds=sum(r["duration"] for r in sample),
                          groups=Counter(r["session"] for r in sample)), sort_keys=True))
    if args.run:
        import tempfile
        import subprocess
        import time
        work = Path(tempfile.mkdtemp(dir=ROOT.parent, prefix="expanded-"))
        predictions = work / "predictions.jsonl"
        with (work / "build.log").open("xb") as stream:
            subprocess.run(["swift","build","--build-system","native","--scratch-path",".build/work",
                            "--force-resolved-versions","--product","Evaluate","-c","release"],
                           stdout=stream, stderr=subprocess.STDOUT, check=True, timeout=300)
        binary = Path(".build/work/release/Evaluate")
        print(json.dumps(dict(run=work.name, binary=digest(binary.read_bytes()), realtime=False)))
        start = time.monotonic()
        process = subprocess.run([binary, ROOT / "expanded.jsonl", predictions, "held-out-fast"],
                                capture_output=True, timeout=900)
        print("unpacedSeconds", time.monotonic()-start, "exit", process.returncode)
        for line in process.stdout.decode().splitlines():
            if line.startswith("file pipeline clips="):
                print(line)
    if predictions:
        _, result = evaluate(sample, read_outputs(sample, predictions))
        print(json.dumps(dict(metrics=result["metrics"], extras=result["extras"],
                              predictions=digest(predictions.read_bytes())), sort_keys=True))
        if args.run:
            require(process.returncode == 0, "incomplete run, inspect local observations")
