"""Offline check of exact projectM vendored files/notices; retains open blockers."""
import argparse
import hashlib
import json
from pathlib import Path
import tarfile


def sha(data):
    return hashlib.sha256(data).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[2])
    args = parser.parse_args()
    repo = args.repo.resolve()
    notices = repo / "assets/visualizations/licenses"
    record = json.loads((notices / "PROJECTM_VENDORED_PROVENANCE.json").read_text(encoding="utf-8"))
    archive = repo / "build/projectm-4.1.8" / record["archive"]["file"]
    if sha(archive.read_bytes()) != record["archive"]["sha256"]:
        raise RuntimeError("Pinned projectM release archive differs")
    files = {}
    with tarfile.open(archive) as package:
        for member in package.getmembers():
            if member.isfile():
                name = member.name.split("/", 1)[1]
                files[name] = package.extractfile(member).read()
    actual = {name: sha(data) for name, data in files.items() if name.startswith("vendor/SOIL2/")}
    if actual != record["files"]:
        raise RuntimeError("Exact vendored SOIL2 file set/hash differs")
    for name, expected in record["preservedNotices"].items():
        if sha((notices / name).read_bytes()) != expected:
            raise RuntimeError(f"Preserved notice differs: {name}")
    for name, comparison in record["sourceNoticeByteComparisons"].items():
        if files[name] != (notices / comparison["notice"]).read_bytes():
            raise RuntimeError(f"Original projectM notice differs: {name}")
    for comparison in record["primaryProjectmByteComparisons"]:
        name = "vendor/SOIL2/" + comparison["source"].rsplit("/", 1)[1]
        if actual[name] != comparison["sha256"] or not comparison["matchesReleaseArchive"]:
            raise RuntimeError(f"Recorded primary-source comparison differs: {name}")
    patch = (repo / "tests/patches/projectm-4.1.8-strict-shader-errors.patch").read_text(encoding="utf-8")
    if any(line.startswith(("--- a/vendor/SOIL2/", "+++ b/vendor/SOIL2/")) for line in patch.splitlines()):
        raise RuntimeError("The strict shader patch now changes vendored SOIL2")
    manifest = json.loads((notices / "SOURCE_MANIFEST.json").read_text(encoding="utf-8"))
    for name in ("PROJECTM_VENDORED_PROVENANCE.json", "PowerVR-SDK-R14.2-MIT.txt"):
        rows = [row for row in manifest if row["file"] == "licenses/" + name]
        if len(rows) != 1 or rows[0]["sha256"] != sha((notices / name).read_bytes()):
            raise RuntimeError(f"Source manifest does not bind {name}")
    print(json.dumps({"status": "PASS exact source and preserved notice verification",
        "sourceArchiveSha256": record["archive"]["sha256"], "vendoredFiles": len(actual),
        "preservedNotices": len(record["preservedNotices"]),
        "exactProjectmNoticeByteMatches": len(record["sourceNoticeByteComparisons"]),
        "strictPatchChangesSOIL2": False, "releaseBlocker": record["releaseBlocker"]}, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, KeyError, tarfile.TarError) as error:
        raise SystemExit(str(error)) from error
