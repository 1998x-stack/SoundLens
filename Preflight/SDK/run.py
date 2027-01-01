#!/usr/bin/env python3
"""Run synthetic-only SDK probes under App Sandbox. Never trigger live input."""
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True, timeout=90)


def probe(folder):
    app = folder / "Check.app"
    bundle = app / "Contents"
    exe = bundle / "MacOS" / "Check"
    samples = bundle / "Resources"
    exe.parent.mkdir(parents=True)
    samples.mkdir()
    (bundle / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": "org.soundlens.preflight.synthetic",
        "CFBundleName": "SoundLens SDK Check",
        "CFBundleExecutable": exe.name,
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "LSMinimumSystemVersion": "26.0",
    }))
    entitlements = folder / "sandbox.plist"
    entitlements.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True}))
    run("xcrun", "swiftc", "-target", "arm64-apple-macosx26.0", "-parse-as-library",
        "-swift-version", "6", "-warnings-as-errors", "Probe.swift", "-o", exe)
    run("/usr/bin/say", "-v", "Samantha", "-o", samples / "en-US.aiff",
        "Good morning. Today is a good day to learn something new.")
    run("/usr/bin/say", "-v", "Tingting", "-o", samples / "zh-CN.aiff",
        "早上好。今天我们一起学习新的知识。")
    run("codesign", "--sign", "-", "--timestamp=none", "--entitlements", entitlements, app)
    run("codesign", "--verify", "--strict", app)
    signed = subprocess.check_output(["codesign", "-d", "--xml", "--entitlements", "-", app],
                                     stderr=subprocess.PIPE)
    if plistlib.loads(signed) != plistlib.loads(entitlements.read_bytes()):
        raise SystemExit("Unexpected entitlements")
    binary = subprocess.check_output(["otool", "-l", exe], text=True)
    if not re.search(r"^\s*minos 26\.0(?:\.0)?$", binary, re.M):
        raise SystemExit("Unexpected deployment target")
    print("arm64 macOS 26.0 Swift 6 ad hoc signature verified, App Sandbox only", flush=True)
    report = folder / "report.txt"
    report.touch()
    run("/usr/bin/open", "-n", "-g", "-W", "--stdout", report, app)
    output = report.read_text()
    print(output, end="")
    if not output.endswith("synthetic SDK probe finished\n"):
        raise SystemExit("Synthetic probe did not complete")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as scratch:
        probe(Path(scratch))
