"""Kill disposable native processes around actual GRDB and ZIP publication boundaries."""
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import tempfile

os.umask(0o077)
root = Path(__file__).resolve().parents[1]
os.chdir(root)
debug = root / ".build/work/debug"
module = root / ".build/work/checkouts/GRDB.swift/Sources/GRDBSQLite/module.modulemap"
subprocess.run(["swift","build","--build-system","native","--scratch-path",".build/work",
                "--force-resolved-versions","--product","Evaluate"], check=True,
               stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=240)
objects = [p for p in (debug/"Evaluate.product/Objects.LinkFileList").read_text().splitlines()
           if Path(p).parent.name == "GRDB.build"]
code = Path("Sources/Storage/Backup.swift").read_text()
# Add cut points only to the disposable target. A single-page step guarantees
# a real open SQLite destination transaction before the midway kill.
for original, replacement in [
    ('try data.write(to: url, options: .atomic)', 'ArchiveCrash.cut("publish"); try data.write(to: url, options: .atomic)'),
    ('try pool.barrierWriteWithoutTransaction', 'ArchiveCrash.cut("staged"); try pool.barrierWriteWithoutTransaction'),
    ('try copy.read { try $0.backup(to: live) }', '''try copy.read { source in
                        try source.backup(to: live, pagesPerStep: 1) { step in
                            if !step.isCompleted && step.remainingPageCount < step.totalPageCount {
                                ArchiveCrash.cut("midway")
                            }
                        }
                    }
                    ArchiveCrash.cut("committed")''')]:
    if code.count(original) != 1:
        raise ValueError("review changed cut point")
    code = code.replace(original, replacement)

with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    instrumented = work / "Backup.swift"
    instrumented.write_text(code)
    source = [p for p in sorted(Path("Sources/Storage").glob("*.swift")) if p.name != "Backup.swift"]
    exe = work / "ArchiveCrash"
    subprocess.run(["xcrun","swiftc","-parse-as-library","-target","arm64-apple-macosx26.0",
                    "-swift-version","6","-warnings-as-errors","-I",debug/"Modules",
                    "-Xcc",f"-fmodule-map-file={module}",*source,instrumented,"App/ArchiveCrash.swift",
                    *objects,"-o",exe], check=True, timeout=120)
    print("instrumentedSHA256", hashlib.sha256(instrumented.read_bytes()).hexdigest())
    for point in ("publish", "staged", "midway", "committed"):
        data = work / point
        data.mkdir()

        def run(mode, expected=0):
            proc = subprocess.run([exe, mode, data], capture_output=True, timeout=30)
            if proc.returncode != expected:
                raise ValueError(f"{point}/{mode} exit {proc.returncode}")

        run("setup")
        old = (data/"saved.zip").read_bytes()
        run(point, -signal.SIGKILL)
        if (data/"saved.zip").read_bytes() != old:
            raise ValueError("published backup changed before commit")
        leftovers = sum(len(list(d.glob("stage-*"))) for d in [data/"live", data/"incoming"])
        for _ in range(2):
            run("reopen" if point == "committed" else "check")
        run("retry")
        run("reopen")
        print(json.dumps(dict(cut=point, signal="SIGKILL", reopens=2, staleStages=leftovers,
                              originalZipUnchanged=True, retry="ok", checks=["sqlite","fk","fts","search"])))
