"""Inspect the developer bundle, install it in a disposable directory, exercise and tamper-check it."""
from hashlib import sha256
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

ALLOWED = {"Info.plist", "_CodeSignature/CodeResources", "MacOS/SoundLens", "Resources/GRDB-LICENSE.txt",
           "Resources/GRDB_GRDB.bundle/PrivacyInfo.xcprivacy", "Resources/GRDB_GRDB.bundle/Info.plist"}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def run(*args, timeout=50):
    return subprocess.run(args, capture_output=True, check=True, timeout=timeout).stdout


def inspect(app):
    root = app / "Contents"
    require(not app.is_symlink() and list(app.iterdir()) == [root], "unexpected top-level item")
    require(not root.is_symlink() and not any(p.is_symlink() for p in root.rglob("*")), "bundle symlink")
    files = {str(p.relative_to(root)) for p in root.rglob("*") if p.is_file()}
    require(files == ALLOWED, "unexpected bundle inventory")
    require(all(p.is_file() or p.is_dir() for p in root.rglob("*")), "special file")
    run("codesign","--verify","--deep","--strict",app)
    ent = run("codesign","-d","--xml","--entitlements","-",app)
    require(not ent or plistlib.loads(ent) == {}, "unexpected developer entitlements")
    main = root / "MacOS/SoundLens"
    require(run("xcrun","lipo","-archs",main).strip() == b"arm64", "wrong architecture")
    require(b"python" not in run("otool","-L",main).lower(), "Python dependency")
    info = plistlib.loads((root/"Info.plist").read_bytes())
    require(info == plistlib.loads(Path("App/Info.plist").read_bytes()), "changed metadata")
    require(info["LSMinimumSystemVersion"] == "26.0" and info["CFBundleIdentifier"] == "org.soundlens.desktop"
            and info["NSMicrophoneUsageDescription"] and info["NSAudioCaptureUsageDescription"], "app metadata")
    return {n:sha256((root/n).read_bytes()).hexdigest() for n in sorted(files)}


def main():
    os.umask(0o077)
    app = Path(".build/SoundLens.app")
    config = sys.argv[1]
    hashes = inspect(app)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        archive = work/"developer.zip"
        run("ditto","-c","-k","--keepParent",app,archive)
        run("ditto","-x","-k",archive,work)
        installed = work/"SoundLens.app"
        require(hashes == inspect(installed), "changed installed content")
        binary = installed/"Contents/MacOS/SoundLens"
        # Direct execution uses the unchanged signature and a fresh smoke library.
        # Do not route a smoke command to the user's already running bundle ID.
        require(b"SoundLens launch OK" in run(binary,"--smoke"), "launch failed")
        if config == "release":
            fixture = work/"fixture.flac"
            shutil.copyfile(sys.argv[2],fixture)
            for _ in range(3):
                output = run(binary,"--smoke","--exercise",fixture,timeout=115)
                require(b"UI library" in output and b"partialSeconds=" in output,"file exercise failed")
                print(next(line for line in output.decode().splitlines() if line.startswith("partialSeconds=")))
        resource = installed/"Contents/Resources/GRDB-LICENSE.txt"
        resource.chmod(0o600)  # SwiftPM copies the license read-only. Change only this disposable copy.
        resource.write_bytes(resource.read_bytes()+b"tamper")
        damaged = subprocess.run(["codesign","--verify","--strict",installed],capture_output=True)
        require(damaged.returncode != 0, "tampered resource accepted")
        print(json.dumps(dict(configuration=config, hashes=hashes, signature="ad hoc", entitlements=[],
                              installedIdentical=True, smoke=True, tamperRejected=True, bytes=binary.stat().st_size)))


if __name__ == "__main__":
    main()
