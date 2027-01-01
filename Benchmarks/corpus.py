"""Materialize a frozen, small public speech sample. Never uploads or runs a model."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tarfile

ROOT = Path(__file__).resolve().parents[1] / ".state/experiments/corpus"
LIBRI = "https://www.openslr.org/resources/12/test-clean.tar.gz"
FLEURS = ("https://huggingface.co/datasets/google/fleurs/resolve/"
          "70bb2e84b976b7e960aa89f1c648e09c59f894dd/data/cmn_hans_cn/")
INPUTS = {
    "english.prefix": (LIBRI, 33554432, "7ac8d52cc14b96a69ba74617c05bdb8b4de9d741151f765ea5965630d5fb6196"),
    "mandarin.prefix": (FLEURS + "audio/test.tar.gz", 12582912,
                        "5ef45c4716b52289b5a80158fc2d43ff9735a66cf9fd30b52f8c8de94bb7b7f9"),
    "mandarin.tsv": (FLEURS + "test.tsv", 491487,
                     "5734461648f816181d7dab5fc79204b18c4b9bc2cd5138225b25c72d18385d21"),
}
FROZEN = "1afe63e69c92f19289a96d0fdc3adb54132cc04ae4fe5389603aed127ba02ddf"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def require(ok, message):
    if not ok:
        raise ValueError(message)


def fetch(url, size):
    # Short, bounded requests work on slow mirrors. Verify concatenated bytes
    # before parsing any archive or writing it to disk.
    stride = 8 * 1024 * 1024 if url == LIBRI else size

    def part(offset):
        end = min(offset + stride, size)
        result = subprocess.run(["curl", "-q", "-fsSL", "--proto", "=https", "--max-time", "300",
                                 "--retry", "2", "--retry-max-time", "360",
                                 "--range", f"{offset}-{end-1}", "--max-filesize", str(end-offset), url],
                                capture_output=True, check=True)
        require(len(result.stdout) == end-offset, "wrong response size")
        return result.stdout

    with ThreadPoolExecutor(max_workers=2) as workers:
        return b"".join(workers.map(part, range(0, size, stride)))


def inputs(folder, download):
    for name, (url, size, expected) in INPUTS.items():
        path = folder / name
        if not path.exists() and download:
            data = fetch(url, size)
            require(digest(data) == expected, "download digest mismatch")
            with path.open("xb") as target:
                target.write(data)
        require(path.is_file() and path.stat().st_size == size and digest(path.read_bytes()) == expected,
                f"{name} missing or changed")


def make_row(folder, rel, data, locale, speaker, session, split, duration, reference):
    path = folder / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        require(path.read_bytes() == data, "existing clip changed")
    else:
        path.write_bytes(data)
    return dict(id=path.stem, path=rel, locale=locale, speaker=speaker, session=session, split=split,
                noise="clean-read" if locale == "en-US" else "read-ungraded",
                duration=duration, sha256=digest(data), reference=reference, referenceVersion=1,
                license="CC-BY-4.0", authorization="public-licensed-evaluation",
                source=LIBRI if locale == "en-US" else FLEURS)


def english(folder):
    # Select by archive order, before evaluating any hypotheses.
    speakers = ["6930", "1320", "5639", "260"]
    wanted, references = {}, {}
    with tarfile.open(folder / "english.prefix", "r|gz") as archive:
        for m in archive:
            if not m.isfile() or not m.name.startswith("LibriSpeech/test-clean/"):
                continue
            name = Path(m.name).name
            speaker = name.split("-")[0]
            if speaker not in speakers:
                continue
            if name.endswith(".trans.txt"):
                for line in archive.extractfile(m).read().decode().splitlines():
                    clip, ref = line.split(" ", 1)
                    references[clip] = ref
            elif name.endswith(".flac"):
                clips = wanted.setdefault(speaker, {})
                if len(clips) < (2 if speaker == "6930" else 4):
                    clips[name[:-5]] = archive.extractfile(m).read()
            if (sum(map(len, wanted.values())) == 14 and
                    all(clips.keys() <= references.keys() for clips in wanted.values())):
                break
    for speaker, clips in wanted.items():
        for clip, data in clips.items():
            # FLAC STREAMINFO includes sample rate, channels, depth and sample count.
            require(data.startswith(b"fLaC"), "invalid FLAC header")
            info = int.from_bytes(data[18:26], "big")
            require((info >> 44) == 16000, "unexpected FLAC rate")
            duration = (info & ((1 << 36) - 1)) / 16000
            session = clip.rsplit("-", 1)[0]
            rel = f"LibriSpeech/test-clean/{session.replace('-', '/')}/{clip}.flac"
            yield make_row(folder, rel, data, "en-US", speaker, session,
                           "development" if speaker == "6930" else "held-out",
                           duration, references[clip])


def mandarin(folder):
    references = {}
    for line in (folder / "mandarin.tsv").read_text().splitlines():
        ident, name, raw, _, _, frames, _ = line.split("\t")
        references[name] = ident, raw, int(frames)
    seen = set()
    with tarfile.open(folder / "mandarin.prefix", "r|gz") as archive:
        for m in archive:
            name = Path(m.name).name
            if name not in references:
                continue
            ident, raw, frames = references[name]
            if ident in seen:
                continue
            seen.add(ident)
            data = archive.extractfile(m).read()
            require(data.startswith(b"RIFF") and int.from_bytes(data[24:28], "little") == 16000
                    and len(data) == 58 + frames * 4, "unexpected FLEURS audio")
            # No reliable individual speaker or session labels. Keep the entire cohort together.
            yield make_row(folder, f"FLEURS/{name}", data, "zh-CN", "fleurs-unknown",
                           "fleurs-test", "held-out", frames / 16000, raw)
            if len(seen) == 10:
                break


def validate(rows, folder):
    groups, ids, hashes = {}, set(), set()
    for row in rows:
        require(row.get("license") == "CC-BY-4.0" and
                row.get("authorization") == "public-licensed-evaluation" and
                row.get("source") in (LIBRI, FLEURS), "missing authorization or license")
        require(row["split"] in ("development", "validation", "held-out"), "invalid split")
        for key in ("speaker", "session"):
            group = key, row[key]
            require(row[key] and groups.setdefault(group, row["split"]) == row["split"], "group leakage")
        require(row["id"] and row["id"] not in ids and row["sha256"] not in hashes, "duplicate clip")
        ids.add(row["id"])
        hashes.add(row["sha256"])
        require(row["reference"].strip() and row["referenceVersion"] == 1 and
                row["noise"] and 0 < row["duration"] < 120, "invalid labels")
        path = (folder / row["path"]).resolve()
        require(path.is_relative_to(folder.resolve()) and path.is_file() and
                digest(path.read_bytes()) == row["sha256"], "clip hash mismatch")
    require(ids, "empty manifest")


def load(path):
    data = path.read_bytes()
    require(digest(data) == FROZEN, "manifest hash mismatch")
    rows = [json.loads(line) for line in data.splitlines()]
    validate(rows, path.parent)
    return rows


def build(folder, download):
    folder.mkdir(parents=True, exist_ok=True)
    inputs(folder, download)
    rows = list(english(folder)) + list(mandarin(folder))
    validate(rows, folder)
    data = "".join(json.dumps(r, sort_keys=True, ensure_ascii=False) + "\n" for r in rows).encode()
    require(digest(data) == FROZEN, "unexpected manifest")
    path = folder / "manifest.jsonl"
    if path.exists():
        require(path.read_bytes() == data, "existing manifest changed")
    else:
        path.write_bytes(data)
    return path


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--download", action="store_true", help="fetch missing pinned archive prefixes")
    manifest = build(ROOT, parser.parse_args().download)
    clips = load(manifest)
    print(json.dumps(dict(sha256=FROZEN, clips=len(clips), seconds=sum(x["duration"] for x in clips))))
