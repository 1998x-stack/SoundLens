"""Paired developer-only file scheduling experiment. Never edits the shipping implementation."""
from pathlib import Path
import hashlib
import json
import os
import statistics
import subprocess
import tempfile

from corpus import ROOT, FROZEN, load
from score import tokens, errors

os.umask(0o077)
clips = [row for row in load(ROOT / "manifest.jsonl") if row["split"] == "development"]
assert len(clips) == 2 and all(row["locale"] == "en-US" for row in clips)
by_mode = {100: [], 50: []}
with tempfile.TemporaryDirectory() as temp:
    folder = Path(temp)
    audio = Path("Sources/Audio")
    epoch = (audio / "AudioEpoch.swift").read_text()
    baseline = "AVAudioFrameCount(format.sampleRate / 10)"
    assert epoch.count(baseline) == 1
    print("Development only", FROZEN, "source", hashlib.sha256(epoch.encode()).hexdigest())
    for ms in by_mode:
        trial = folder / "AudioEpoch.swift"
        trial.write_text(epoch.replace(baseline, f"AVAudioFrameCount(format.sampleRate / {1000//ms})"))
        subprocess.run(["xcrun","swiftc","-target","arm64-apple-macosx26.0","-swift-version","6","-O",
                        "-parse-as-library",trial,*sorted(p for p in audio.glob("*.swift") if p.name != trial.name),
                        "Benchmarks/Latency.swift","-o",folder/str(ms)],check=True)
    for n in range(3):
        for index,clip in enumerate(clips):
            for ms in ([100,50] if (n+index)%2 == 0 else [50,100]):
                path = folder/"local.json"
                result = subprocess.run([folder/str(ms), ROOT/clip["path"],path],
                                        capture_output=True, timeout=100)
                if result.returncode:
                    raise SystemExit(f"Trial failed code {result.returncode} interval {ms} pair {index}/{n}")
                obs = json.loads(path.read_text())
                path.unlink()
                count = errors(tokens(clip["reference"]), tokens(obs.pop("text")))
                obs["wordErrors"] = count["insertions"]+count["deletions"]+count["substitutions"]
                by_mode[ms].append(obs)
                print(json.dumps(dict(intervalMS=ms, pair=index, repeat=n+1, **obs), sort_keys=True))
    for field in ("firstPartial","firstFinal","elapsed","cpu","peakBytes","wordErrors"):
        base, candidate = [[r[field] for r in rows] for rows in by_mode.values()]
        print(field,"median100",statistics.median(base),"median50",statistics.median(candidate),
              "medianPairedDelta",statistics.median([b-a for a,b in zip(base,candidate,strict=True)]))
