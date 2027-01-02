"""Exercise the SwiftUI app in two network-denied launches with an isolated library."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
os.chdir(root)
os.umask(0o077)
clip = Path(".state/experiments/corpus/LibriSpeech/test-clean/6930/75918/6930-75918-0000.flac")
digest = "9ce35224156f071ab58eb7feb8a5ceae600f6f9f353da2a6cbf797b6b1ac8a23"
if not clip.is_file() or hashlib.sha256(clip.read_bytes()).hexdigest() != digest:
    raise SystemExit("Missing licensed development fixture. Run python3.12 Benchmarks/corpus.py --download")
if [pin["identity"] for pin in json.loads(Path("Package.resolved").read_bytes())["pins"]] != ["grdb.swift"]:
    raise SystemExit("Review new dependencies for auxiliary model loads")
work = root / ".build/work"
debug = work / "debug"
subprocess.run(["swift","build","--build-system","native","--scratch-path",work,
                "--force-resolved-versions","--product","SoundLens"],check=True,stdout=subprocess.DEVNULL)
objects = [obj for obj in (debug/"SoundLens.product/Objects.LinkFileList").read_text().splitlines()
           if Path(obj).parent.name != "SoundLens.build"]
module = work/"checkouts/GRDB.swift/Sources/GRDBSQLite/module.modulemap"
# Replace only the developer smoke exercise. The app, menu, views and session code run unchanged.
sources = sorted(p for p in Path("Sources/SoundLens").glob("*.swift") if p.name != "Exercise.swift")
with tempfile.TemporaryDirectory(prefix="soundlens-accept-") as temp:
    folder = Path(temp)
    app = folder / "Cases.app"
    exe = app/"Contents/MacOS/SoundLens"
    exe.parent.mkdir(parents=True)
    resources = app/"Contents/Resources"
    resources.mkdir()
    shutil.copyfile(clip,resources/"fixture.flac")
    info = plistlib.loads(Path("App/Info.plist").read_bytes())
    info["CFBundleIdentifier"] = "org.soundlens.acceptance.session"
    info["CFBundleName"] = "SoundLens Acceptance"
    (app/"Contents/Info.plist").write_bytes(plistlib.dumps(info))
    ent = folder/"permissions.plist"
    ent.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox":True}))
    subprocess.run(["xcrun","swiftc","-parse-as-library","-target","arm64-apple-macosx26.0",
                    "-swift-version","6","-warnings-as-errors","-I",debug/"Modules",
                    "-Xcc",f"-fmodule-map-file={module}",*sources,"App/Acceptance/Session.swift",
                    *objects,"-o",exe],check=True)
    subprocess.run(["codesign","--sign","-","--timestamp=none","--entitlements",ent,app],check=True,stderr=subprocess.PIPE)
    subprocess.run(["codesign","--verify","--strict",app],check=True)
    actual = subprocess.check_output(["codesign","-d","--xml","--entitlements","-",app],stderr=subprocess.PIPE)
    if plistlib.loads(actual) != plistlib.loads(ent.read_bytes()):
        raise SystemExit("Unexpected entitlements")
    reports = []
    for phase in ("first","second"):
        output = folder/phase
        output.touch()
        subprocess.run(["open","-n","-g","-W","--stdout",output,app,"--args",
                        "--smoke","--exercise",phase],check=True,timeout=100)
        lines = output.read_text().splitlines()
        rows = [json.loads(line) for line in lines if line.startswith("{")]
        print(*lines,sep="\n")
        if not rows or not rows[-1].get("finished"):
            raise SystemExit(f"Missing {phase} launch observations")
        reports.append(rows[-1])
    if [r["phase"] for r in reports] != ["first","second"] or any(
            r["finals"] < 1 or r["selection"] != "None" or r["http"] or r["modelFiles"]
            or r["auxLibraries"] or r["provider"] for r in reports):
        raise SystemExit("Native-only launch failed")
    print(json.dumps(dict(test="T-S05-1",observed=dict(selection=reports[-1]["selection"],
          downloads=sum(r["http"] for r in reports),auxiliaryLoads=sum(r["auxLibraries"] for r in reports)),
          details=dict(launches=2,fixtureSHA256=digest,networkEntitlements=[],
                       scope="App Sandbox, Foundation HTTP observer, model cache and loaded images. No host-offline claim."))))
