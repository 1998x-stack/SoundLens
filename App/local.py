"""Build only the product store and GRDB in an app sandbox without network capabilities."""
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
work = root / ".build/work"
debug = work / "debug"
subprocess.run(["swift","build","--build-system","native","--scratch-path",work,
                "--force-resolved-versions","--product","Evaluate"], cwd=root, check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
pins = json.loads((root/"Package.resolved").read_text())["pins"]
if [p["identity"] for p in pins] != ["grdb.swift"]:
    raise SystemExit("Review dependency inventory")
objects = [obj for obj in (debug/"Evaluate.product/Objects.LinkFileList").read_text().splitlines()
           if Path(obj).parent.name in ("Storage.build","GRDB.build")]
module = work/"checkouts/GRDB.swift/Sources/GRDBSQLite/module.modulemap"
with tempfile.TemporaryDirectory() as temp:
    folder = Path(temp)
    app = folder / "Local.app"
    exe = app/"Contents/MacOS/Local"
    exe.parent.mkdir(parents=True)
    (app/"Contents/Info.plist").write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier="org.soundlens.preflight.offlinestore", CFBundleName="Local",
        CFBundleExecutable="Local", CFBundlePackageType="APPL", CFBundleVersion="1",
        LSUIElement=True, LSMinimumSystemVersion="26.0")))
    ent = folder/"permissions.plist"
    ent.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox":True}))
    subprocess.run(["xcrun","swiftc","-parse-as-library","-target","arm64-apple-macosx26.0",
                    "-swift-version","6","-warnings-as-errors","-DLOCAL_ONLY","-I",debug/"Modules",
                    "-Xcc",f"-fmodule-map-file={module}",root/"Tests/StorageTests/LocalTests.swift",
                    *objects,"-o",exe],check=True)
    subprocess.run(["codesign","--sign","-","--timestamp=none","--entitlements",ent,app],check=True,stderr=subprocess.PIPE)
    subprocess.run(["codesign","--verify","--strict",app],check=True)
    actual = subprocess.check_output(["codesign","-d","--xml","--entitlements","-",app],stderr=subprocess.PIPE)
    if plistlib.loads(actual) != plistlib.loads(ent.read_bytes()):
        raise SystemExit("Unexpected entitlements")
    output = folder/"result"
    output.touch()
    subprocess.run(["open","-n","-g","-W","--stdout",output,app],check=True,timeout=60)
    lines = output.read_text().splitlines()
    if len(lines) != 4 or lines[-1] != "resolved=2 sessions=2 network=0":
        raise SystemExit("Local search check did not complete")
    print("Sandbox verified, no network entitlements. Linked storage and GRDB only.")
    for line in lines[:-1]:
        print(json.dumps(json.loads(line),sort_keys=True))
    stats = dict(pair.split("=") for pair in lines[-1].split())
    print(json.dumps(dict(test="T-P01-3",observed=dict(sessions=int(stats["sessions"]),
        vectorDependencies=len(pins)-1,networkRequests=int(stats["network"]))),sort_keys=True))
