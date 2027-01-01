"""Explicit --scoped-tone only. No microphone, global tap or system settings changes."""
import json, os, plistlib, subprocess, sys, tempfile
from pathlib import Path

base=Path(__file__).resolve().parent
os.umask(0o077)
Path(".state/runs").mkdir(parents=True,exist_ok=True)
if sys.argv[1:] not in ([], ["--scoped-tone"]):
    raise SystemExit(64)
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp)
    app=work/'SoundLens Scoped Test.app'
    contents=app/'Contents'
    exe=contents/'MacOS'
    exe.mkdir(parents=True)
    (contents/'Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier="org.soundlens.test.epoch.scoped", CFBundleName="SoundLens Scoped Test",
        CFBundleExecutable="Scoped", CFBundlePackageType="APPL", CFBundleVersion="1", LSUIElement=True,
        LSMinimumSystemVersion="26.0",
        NSAudioCaptureUsageDescription="Capture a generated two-second tone only from the fixture child to validate SoundLens. No microphone or global audio.")))
    swift=["xcrun","swiftc","-parse-as-library","-swift-version","6","-target","arm64-apple-macosx26.0"]
    subprocess.run(swift+["Preflight/SDK/Live.swift","-o",exe/'Tone'],check=True)
    subprocess.run(swift+sorted(Path("Sources/Audio").glob("*.swift"))+[base/"Scoped.swift","-o",exe/"Scoped"],check=True)
    subprocess.run(["codesign","--force","--sign","-","--timestamp=none",app],check=True,stderr=subprocess.PIPE)
    subprocess.run(["codesign","--verify","--strict",app],check=True)
    print("build ok, ad hoc signature verified",flush=True)
    check=work/"idle"
    check.touch()
    subprocess.run(["open","-g","-n","-W","--stdout",check,app,"--args","--idle"],timeout=10,check=True)
    if "idle launch" not in check.read_text(): raise SystemExit("Idle launch failed")
    print("idle launch ok")
    if sys.argv[1:] == []:
        sys.exit()
    if Path(".state/runs/scoped.json").exists():
        raise SystemExit("Prior trial exists")
    report=work/'report'
    report.touch()
    try:
        subprocess.run(["open","-g","-n","-W","--stdout",report,app,"--args","--scoped-tone"],timeout=115,check=True)
    except subprocess.TimeoutExpired:
        print("process timeout")
    output=report.read_text()
    print(output)
    result=dict(status="PASS" if "PASS scoped tone" in output else "BLOCKED",output=output)
    Path(".state/runs/scoped.json").write_text(json.dumps(result, indent=2)+'\n')
    if result['status'] != 'PASS':
        sys.exit(1)
