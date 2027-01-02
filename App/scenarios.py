"""Original scripted fixtures. Test tooling only. Do not treat synthesized speech as corpus data."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import wave

# Distinct dialogue, instructional narration and prepared address.
SCRIPTS = {
    "meeting": [
        ("Samantha", "Let's begin the planning meeting. Which room can we reserve for the workshop on Tuesday?"),
        ("Daniel", "We can use the library. The classroom is closed for repairs."),
        ("Samantha", "Thank you. I will reserve the library today. Please send everyone the agenda."),
    ],
    "lecture": [
        ("Samantha", "This chart compares water volume in three tanks. Each horizontal line marks one liter."),
        ("Samantha", "The first column shows two liters, the second shows four, and the third shows six. The volume doubles between the first and second tanks."),
    ],
    "keynote": [
        ("Daniel", "Welcome to our annual conference. Today I want to tell you what changed when we opened our first neighborhood garden."),
        ("Daniel", "Children began bringing their grandparents to plant seeds. A small garden turned strangers into neighbors. I invite you to start one on your street."),
    ],
}


def create(work):
    for role, turns in SCRIPTS.items():
        dst = work / (role+".wav")
        with wave.open(str(dst),"wb") as out:
            out.setparams((1,2,16000,0,"NONE","not compressed"))
            for i,(voice,text) in enumerate(turns):
                part=work/f"{role}-{i}.wav"
                subprocess.run(["/usr/bin/say","-v",voice,"--file-format=WAVE","--data-format=LEI16@16000",
                                "-o",part,text],check=True,timeout=35)
                with wave.open(str(part)) as src:
                    if src.getparams()[:3] != (1,2,16000) or src.getnframes() < 16000:
                        raise ValueError("missing speech")
                    out.writeframes(src.readframes(src.getnframes()))
                    out.writeframes(bytes(16000))
        if role == "lecture":
            # A three-column tank diagram aligned to the narration, with one line per liter.
            chart = ["drawbox=x=64:y=312:w=512:h=3:color=black:t=fill"]
            for i in range(3):
                height=80*(i+1)
                chart.append(f"drawbox=x={115+160*i}:y={312-height}:w=90:h={height}:color=0x106689:t=fill")
            for i in range(1,7):
                chart.append(f"drawbox=x=64:y={312-40*i}:w=512:h=2:color=0xa5bfcc:t=fill")
            video=work/"lecture.mov"
            subprocess.run(["ffmpeg","-nostdin","-loglevel","error","-f","lavfi","-i","color=white:s=640x360:r=4",
                            "-i",dst,"-vf",",".join(chart),"-c:v","libx264","-c:a","copy","-shortest",video],
                           check=True,timeout=60)
            tracks = json.loads(subprocess.check_output(["ffprobe","-loglevel","error","-show_entries",
                                 "stream=codec_type","-of","json",video]))["streams"]
            if sorted(stream["codec_type"] for stream in tracks) != ["audio","video"]:
                raise ValueError("lecture needs both tracks")
            dst.unlink()
            dst=video
        print(json.dumps(dict(role=role,turns=len(turns),synthetic=True,
                              sha256=hashlib.sha256(dst.read_bytes()).hexdigest())))


if __name__ == "__main__":
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as temp:
        folder=Path(temp)
        create(folder)
        log=Path(".state/runs/roles.log")
        log.parent.mkdir(exist_ok=True,parents=True)
        with log.open("wb") as f:
            subprocess.run(["swift","test","--build-system","native","--scratch-path",".build/work",
                            "--force-resolved-versions","--filter","nativeScenarioFiles"],stdout=f,stderr=subprocess.STDOUT,
                           env=dict(os.environ,SL_SCENARIOS=temp),check=True,timeout=220)
        row,=[json.loads(line[6:]) for line in log.read_text().splitlines() if line.startswith("ROLES ")]
        print(json.dumps(row,sort_keys=True))
