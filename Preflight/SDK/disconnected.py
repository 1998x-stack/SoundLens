"""Run a prebuilt file-only smoke in an isolated environment. Never change networking."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

if __package__:
    from .offline import OfflineUnconfirmed, require_offline
else:
    from offline import OfflineUnconfirmed, require_offline

ROOT = Path(__file__).resolve().parents[2]
BINARY = ROOT / ".build/SoundLens.app/Contents/MacOS/SoundLens"
FIXTURE = ROOT / ".state/experiments/corpus/LibriSpeech/test-clean/6930/75918/6930-75918-0000.flac"
CLIP = "9ce35224156f071ab58eb7feb8a5ceae600f6f9f353da2a6cbf797b6b1ac8a23"


def observe(cmd, folder, timeout=130):
    """Keep observations local. Terminate only the isolated child on lost isolation."""
    log = folder / "observed"
    require_offline()
    checks = 1
    started = time.monotonic()
    with log.open("xb") as stream:
        child = subprocess.Popen(cmd, cwd=folder, stdout=stream, stderr=subprocess.DEVNULL)
        try:
            while child.poll() is None:
                if time.monotonic() - started >= timeout:
                    raise OfflineUnconfirmed("probe timed out")
                require_offline()
                checks += 1
                try:
                    child.wait(timeout=.5)
                except subprocess.TimeoutExpired:
                    continue
            require_offline()
            checks += 1
            if child.returncode:
                raise OfflineUnconfirmed("file workflow failed")
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()
    return checks, time.monotonic()-started


def verify():
    require_offline()
    if sha256(FIXTURE.read_bytes()).hexdigest() != CLIP:
        raise OfflineUnconfirmed("wrong fixture")
    subprocess.run(["codesign", "--verify", "--strict", BINARY.parents[1]], check=True)
    before = sha256(BINARY.read_bytes()).hexdigest()
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        clip = work / "fixture.flac"
        shutil.copyfile(FIXTURE, clip)
        checks, elapsed = observe([BINARY, "--smoke", "--exercise", clip], work)
        if not (work/"observed").read_text().startswith("UI library, hidden panel"):
            raise OfflineUnconfirmed("no successful file observation")
    if before != sha256(BINARY.read_bytes()).hexdigest():
        raise OfflineUnconfirmed("binary changed")
    print(json.dumps(dict(fileOnly=True, routeChecks=checks, elapsedSeconds=elapsed,
                          executable=before, fixture=CLIP, egressMeasured=False, L120=False)))


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    try:
        if args.check_only:
            require_offline()
            print("No default routes detected. No application launched.")
        else:
            verify()
    except (OfflineUnconfirmed, OSError, subprocess.SubprocessError) as exc:
        raise SystemExit(f"Offline evidence withheld. {exc}")
