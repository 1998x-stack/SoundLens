"""Prepare isolated file-only SpeechAnalyzer benchmark variants from one Git commit."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from corpus import ROOT, FROZEN, digest, load, require
from score import evaluate, paired, read_outputs

BEFORE = """            try await analyzer.prepareToAnalyze(in: output)
            trace?.mark(.prepared)"""
AFTER = """            switch source {
            case .file: break
            default:
                try await analyzer.prepareToAnalyze(in: output)
                trace?.mark(.prepared)
            }"""


def replace(path, before, after):
    source = path.read_text()
    require(source.count(before) == 1, "source changed, review experiment")
    path.write_text(source.replace(before, after))


def build(work, binaries, quality):
    epoch = work / "Sources/Audio/AudioEpoch.swift"
    evaluator = work / "Sources/Evaluate/Evaluate.swift"
    if quality:
        # Unpaced throughput and final quality only. Keep paced UI replay separate.
        replace(evaluator, "locale: clip.locale, retain: false)", "locale: clip.locale, retain: false, realtime: false)")
    for variant in ("baseline", "candidate"):
        if variant == "candidate":
            replace(epoch, BEFORE, AFTER)
        directory = binaries / variant
        directory.mkdir()
        with (directory / "build.log").open("wb") as log:
            args = (["swift","build","--build-system","native","--scratch-path",".build/work",
                     "--force-resolved-versions","--product","Evaluate","-c","release"]
                    if quality else ["bash","tools/app.sh","release"])
            subprocess.run(args, cwd=work, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=300)
        if quality:
            binary = directory / "Evaluate"
            shutil.copy2(work / ".build/work/release/Evaluate", binary)
        else:
            bundle = directory / "SoundLens.app"
            shutil.copytree(work / ".build/SoundLens.app", bundle)
            binary = bundle / "Contents/MacOS/SoundLens"
        print(json.dumps(dict(variant=variant, epochSHA256=digest(epoch.read_bytes()),
                              evaluatorSHA256=digest(evaluator.read_bytes()), binarySHA256=digest(binary.read_bytes()))),
              flush=True)


def quality(binaries):
    rows = [r for r in load(ROOT / "manifest.jsonl") if r["split"] == "held-out"]
    duration = sum(r["duration"] for r in rows)
    groups = {}
    succeeded = True
    for variant in ("candidate", "baseline"):
        directory = binaries / variant
        output = directory / "observations.jsonl"
        start = time.monotonic()
        run = subprocess.run([directory / "Evaluate", ROOT / "manifest.jsonl", output, "held-out"],
                             capture_output=True, timeout=600)
        elapsed = time.monotonic() - start
        g, report = evaluate(rows, read_outputs(rows, output))
        groups[variant] = g
        succeeded &= run.returncode == 0 and report['extras']['failures'] == 0
        print(json.dumps(dict(variant=variant, outputSHA256=digest(output.read_bytes()),
                              seconds=elapsed, audioSeconds=duration, unpacedRTF=elapsed/duration,
                              throughput=duration/elapsed, exit=run.returncode,
                              metrics=report["metrics"], extras=report["extras"])), flush=True)
    require(succeeded, "held-out failures, scores retained")
    print(json.dumps(dict(pairedQuality={k: paired(g, groups["candidate"][k])
                                        for k,g in groups["baseline"].items()})))


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("commit", help="full commit SHA with instrumentation")
    parser.add_argument("--quality", action="store_true", help="unpaced held-out throughput and final text")
    args = parser.parse_args()
    require(len(args.commit) == 40 and all(c in "0123456789abcdef" for c in args.commit), "expected Git SHA")
    subprocess.run(["git","merge-base","--is-ancestor",args.commit,"HEAD"], check=True)
    archive = subprocess.check_output(["git","archive",args.commit,"--","Sources","Tests",
                                       "Package.swift","Package.resolved","App/Info.plist",
                                       "Preflight/SDK/compatibility.sh","tools/app.sh"])
    binaries = Path(tempfile.mkdtemp(dir=ROOT.parent, prefix="lazy-"))
    print(json.dumps(dict(commit=args.commit, archiveSHA256=digest(archive), unpaced=args.quality,
                          run=binaries.name, manifest=FROZEN)), flush=True)
    with tempfile.TemporaryDirectory() as temp:
        subprocess.run(["tar","-xf","-","-C",temp], input=archive, check=True)
        build(Path(temp), binaries, args.quality)
    if args.quality:
        quality(binaries)
    else:
        subprocess.run(["python3.12","Benchmarks/paired.py",binaries/"baseline/SoundLens.app",
                        binaries/"candidate/SoundLens.app"], check=True)


if __name__ == "__main__":
    main()
