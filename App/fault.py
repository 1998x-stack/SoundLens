"""Kill an isolated synthetic writer at an uncommitted transaction, then restart twice."""
import json
import os
from pathlib import Path
import signal
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    os.umask(0o077)
    work = ROOT / ".build/work"
    debug = work / "debug"
    subprocess.run(["swift", "build", "--build-system", "native", "--scratch-path", work,
                    "--force-resolved-versions", "--product", "Evaluate"], cwd=ROOT, check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=240)
    objects = [obj for obj in (debug / "Evaluate.product/Objects.LinkFileList").read_text().splitlines()
               if Path(obj).parent.name != "Evaluate.build"]
    module = work / "checkouts/GRDB.swift/Sources/GRDBSQLite/module.modulemap"
    with tempfile.TemporaryDirectory() as temp:
        program, data = Path(temp) / "Writer", Path(temp) / "Library"
        subprocess.run(["xcrun", "swiftc", "-target", "arm64-apple-macosx26.0", "-swift-version", "6",
                        "-warnings-as-errors", "-parse-as-library", "-D", "SOUNDLENS_WRITER_FAULT",
                        "-I", debug / "Modules", "-Xcc", f"-fmodule-map-file={module}",
                        ROOT / "Tests/StorageTests/FaultTests.swift", *objects, "-o", program],
                       cwd=ROOT, check=True, timeout=120)

        def run(mode):
            return subprocess.run([program, mode, data], timeout=30, capture_output=True,
                                  env={**os.environ, "SOUNDLENS_WRITER_FAULT": "1"})

        interrupted = run("interrupt")
        if interrupted.returncode != -signal.SIGKILL:
            raise ValueError(f"writer did not reach injected kill: {interrupted.returncode}")
        records = []
        for _ in range(2):
            process = run("inspect")
            if process.returncode:
                raise ValueError(f"restart failed: {process.returncode}")
            records.append(json.loads(process.stdout))
        observed = dict(sealedRecoveredOnce=([r["repaired"] for r in records] == [1, 0]
                                           and all(r["sealed"] == 1 and r["staged"] for r in records)),
                        unexplainedLoss=sum(r["gaps"] != 1 or r["uncommittedHits"] != 0 for r in records),
                        automaticCapture=any(r["recording"] for r in records))
        print(json.dumps(dict(test="T-A03-1", observed=observed, details=records), sort_keys=True))
        if not observed["sealedRecoveredOnce"] or observed["automaticCapture"] or observed["unexplainedLoss"]:
            raise ValueError("unexpected recovery result")


if __name__ == "__main__":
    main()
