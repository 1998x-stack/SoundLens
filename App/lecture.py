"""Original bilingual lesson. Local macOS voices, no audio or recognition text exported."""
from hashlib import sha256
import json
import sqlite3
import sys
import os
import shutil
from pathlib import Path
import subprocess
import tempfile
import wave

# Each minute allows time to draw the diagram, calculate or answer the prompt.
LESSON = [
    ("Imagine a river carrying sand into a lake. Why does the water near the shore look brown while the center looks blue? Today we will build a simple model and test its predictions. Draw a map with the river on the left, the lake on the right, and three sampling stations along a straight line from the river mouth. Label the stations A, B, and C.",
     "今天讨论河水进入湖泊之后的变化。请画出河口和三个采样点，标出水流方向。先写下你的预测，再看实验结果。"),
    ("First separate the observation from the explanation. Brown water is an observation. Small particles suspended in the water are one possible explanation. Color can also be affected by dissolved materials or by reflections from the bottom. To distinguish these alternatives, collect a sample in a clear jar, hold it against a white background, and compare the sample before and after filtration.",
     "颜色是观察结果，颗粒悬浮是一种可能的解释。溶解物质也会影响水色。想一想，过滤前后的颜色变化能说明什么？"),
    ("Next consider the motion of a single sand grain. Gravity pulls it downward while the surrounding fluid resists its motion. After a short adjustment the grain may fall at an approximately constant speed. We call that speed the settling velocity. In a quiet column of water, divide the distance traveled by the time required to estimate this velocity. Keep the units consistent.",
     "在静水中观察一颗砂粒。它逐渐达到近似恒定的下落速度。用下落距离除以时间，注意距离和时间的单位。"),
    ("Suppose a grain falls ten centimeters in five seconds. Its average downward speed is two centimeters per second. Now consider a column one meter deep. At the same speed, a grain released at the surface would reach the bottom in fifty seconds. Write the conversion from meters to centimeters in your notebook and check that the units cancel correctly.",
     "十厘米的距离用了五秒，因此平均速度是每秒两厘米。水深一米时需要多少秒？请把换算步骤写在纸上。"),
    ("In a moving stream the grain also travels sideways. Imagine water moving at twenty centimeters per second. During a fifty second fall, it could carry the grain ten meters. This estimate assumes the current stays constant with depth. In real channels the flow often slows near the bottom. Draw the predicted trajectory and show how it changes in slower water.",
     "水流同时推动颗粒向前运动。请画出下落和水平移动形成的轨迹。如果靠近河床的水流变慢，落点会怎样变化？"),
    ("Here is our research question. How does sediment concentration change with distance from the river mouth? Can sediment particles of different sizes explain the pattern? Mark this question in your notes. To test it we will compare equal volumes of water at the three stations and separate the samples into size classes. Write down two outcomes that would contradict our model.",
     "请记下研究问题。离河口越远，泥沙浓度如何变化？不同粒径能否解释这种规律？请提出两个可能推翻模型的观察结果。"),
    ("We need a sampling plan that allows a fair comparison. Collect samples at the same depth and at similar times. Record wind speed and recent rainfall because both can affect the distribution of particles. Repeat each measurement with separate samples. Three readings of one bottle estimate instrument variability, but they cannot describe all of the variation across the lake.",
     "要公平比较，采样的深度和时间需要一致。还要记录风速和降雨。请区分同一瓶水的重复测量和独立采集的样品。"),
    ("To measure concentration, weigh a clean dry filter, pass a known volume of lake water through it, and dry the filter again. The difference in mass estimates the mass of retained particles. Divide by the volume of water. If one liter leaves twelve milligrams on a filter, the measured concentration is twelve milligrams per liter. What would happen if the filter were still damp?",
     "先称量干燥的滤纸，再过滤已知体积的水，重新干燥后称量。两次质量之差除以水的体积。没有完全干燥会带来什么误差？"),
    ("Now plot the results. Place distance on the horizontal axis and measured concentration on the vertical axis. Show every independent sample before drawing a line through the averages. If the middle station has a surprising value, look for a tributary or a shallow region nearby. Check the field notes before deciding whether a measurement should be repeated.",
     "横轴表示距离，纵轴表示浓度。把每个独立样品都画出来。如果中间的采样点与预期不符，回顾记录，检查附近是否有支流。"),
    ("To finish, compare the original prediction with the measurements. A decrease in concentration would support the settling model, but other processes such as dilution can produce a similar pattern. An additional experiment could track a dissolved tracer that moves with the water. Explain how this comparison could help distinguish dilution from settling. Record the remaining uncertainty and one next step.",
     "最后比较预测和测量结果。浓度降低也可能来自稀释。请设计一个对照实验，说明如何区分这两种机制，并记录仍然存在的不确定性。")
]


def render(root):
    path = root / "lesson.wav"
    spans = []
    with wave.open(str(path),"wb") as out:
        out.setparams((1,2,16000,0,"NONE","not compressed"))
        for i, pair in enumerate(LESSON):
            total = 0
            for j, (voice, text) in enumerate(zip(["Samantha","Tingting"],pair,strict=True)):
                part = root / f"part-{i}-{j}.wav"
                subprocess.run(["/usr/bin/say","-v",voice,"-r","160","-o",part,
                                "--file-format=WAVE","--data-format=LEI16@16000",text],check=True,timeout=40)
                with wave.open(str(part)) as src:
                    if src.getparams()[:3] != (1,2,16000) or src.getnframes() < 5*16000:
                        raise ValueError("unexpected voice format or duration")
                    spans.append(src.getnframes())
                    out.writeframes(src.readframes(src.getnframes()))
                    out.writeframes(bytes(32000))
                    total += src.getnframes()+16000
            if total > 960000:
                raise ValueError(f"section {i} exceeds one minute")
            out.writeframes(bytes((960000-total)*2))
    print(json.dumps(dict(fixture="original hydrology lecture, local synthetic voices", frames=out.getnframes(),
                          sha256=sha256(path.read_bytes()).hexdigest(), voicedFileFrames=spans,
                          questionStartSeconds=300)),flush=True)


def main():
    os.umask(0o077)
    folder = Path(".state/runs").resolve()
    folder.mkdir(exist_ok=True,parents=True)
    with tempfile.TemporaryDirectory() as tmp:
        work=Path(tmp)
        render(work)
        for phase in ("record","reopen"):
            log=folder/f"lecture-{phase}.log"
            with log.open("wb") as output:
                result = subprocess.run(["swift","test","--force-resolved-versions","--build-system","native",
                                "--scratch-path",".build/work","--filter","lectureBookmark"],
                               env=dict(os.environ,SL_LESSON=str(work),SL_PHASE=phase),
                               stdout=output,stderr=subprocess.STDOUT,timeout=800)
            if result.returncode:
                failed = Path(tempfile.mkdtemp(dir=folder,prefix="failed-lecture-"))
                for name in ["diagnostic.json","Library/library.sqlite3","Library/library.sqlite3-wal"]:
                    source = work / name
                    if source.is_file():
                        shutil.copyfile(source, failed/source.name)
                shutil.copyfile(log, failed/log.name)
                raise ValueError(f"{phase} failed, inspect local {failed.name}")
            row,=[json.loads(line[7:]) for line in log.read_text().splitlines() if line.startswith("LESSON ")]
            if phase=="record":
                first=row
            else:
                if first["process"]==row["process"] or first["mark"]!=row["mark"] or first["source"]!=row["source"]:
                    raise ValueError("relaunch or source mismatch")
                print(json.dumps(dict(test="T-P02-1",observed=dict(bookmarkAtQuestion=first["inside"],
                      sourceOpens=row["opened"]),details=dict(bookmarkNS=row["mark"],startNS=row["start"],
                      endNS=row["end"],durationNS=first["duration"],elapsed=first["elapsed"],processes=2))))


def inspect_interruption(name):
    # Only the synthetic file run lives here. Do not open an application library.
    if Path(name).name != name or not name.startswith("failed-lecture-"):
        raise ValueError("expected an isolated interrupted lecture")
    root = Path(".state/runs").resolve()
    work = root / name
    if work.is_symlink() or work.resolve().parent != root:
        raise ValueError("invalid run directory")
    note = json.loads((work/"diagnostic.json").read_bytes())
    db = sqlite3.connect((work/"library.sqlite3").as_uri()+"?mode=ro", uri=True)
    try:
        sessions = db.execute("SELECT state,retention FROM sessions").fetchall()
        gaps = db.execute("SELECT count(*) FROM capture_gaps").fetchone()[0]
        units = db.execute("SELECT count(*) FROM transcript_units").fetchone()[0]
        if (sessions != [("incomplete",0)] or gaps < 1 or units < 1 or
                db.execute("PRAGMA integrity_check").fetchall() != [("ok",)] or
                db.execute("PRAGMA foreign_key_check").fetchall() or
                note["budget"] != "critical" or note["marked"] or
                note["notice"] != "Recording interrupted under critical system pressure."):
            raise ValueError("missing evidence of a controlled early pressure stop")
        print(json.dumps(dict(outcome="incomplete",budget=note["budget"],gaps=gaps,
                              units=units,elapsedNS=note["elapsedNS"],counters=note["counters"],
                              diagnosticSHA256=sha256((work/"diagnostic.json").read_bytes()).hexdigest())))
    finally:
        db.close()


if __name__ == "__main__":
    if len(sys.argv)==3 and sys.argv[1]=="--inspect-interruption":
        inspect_interruption(sys.argv[2])
    elif len(sys.argv)==1:
        main()
    else:
        raise SystemExit("Unexpected lecture arguments")
