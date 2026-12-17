"""Offline check of the clean no-PVR projectM source, hashes and notices."""
import argparse
import hashlib
import json
from pathlib import Path
import sys


def sha(data):
    return hashlib.sha256(data).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[2])
    args = parser.parse_args()
    repo = args.repo.resolve()
    sys.path.insert(0, str(repo / "tests"))
    import projectm_no_pvr
    sanitizer = projectm_no_pvr.manifest()
    notices = repo / "assets/visualizations/licenses"
    record = json.loads((notices / "PROJECTM_VENDORED_PROVENANCE.json").read_text(encoding="utf-8"))
    archive = repo / "build/projectm-4.1.8" / record["archive"]["file"]
    clean = sanitizer["cleaned_archive"]
    if (record["archive"]["file"] != clean["filename"] or
            record["archive"]["sha256"] != clean["sha256"]):
        raise RuntimeError("Vendored provenance is not bound to the approved clean archive")
    files = projectm_no_pvr.verify_clean_archive(archive)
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
        if comparison.get("excludedFromCleanArchive"):
            if name in files or name not in {row["file"] for row in sanitizer["files"] if row["action"] == "delete"}:
                raise RuntimeError(f"Historical excluded-source comparison is not an approved deletion: {name}")
            continue
        if actual[name] != comparison["sha256"] or not comparison["matchesReleaseArchive"]:
            raise RuntimeError(f"Recorded primary-source comparison differs: {name}")
    patch = (repo / "tests/patches/projectm-4.1.8-strict-shader-errors.patch").read_text(encoding="utf-8")
    if any(line.startswith(("--- a/vendor/SOIL2/", "+++ b/vendor/SOIL2/")) for line in patch.splitlines()):
        raise RuntimeError("The strict shader patch now changes vendored SOIL2")
    manifest = json.loads((notices / "SOURCE_MANIFEST.json").read_text(encoding="utf-8"))
    for name in ("PROJECTM_VENDORED_PROVENANCE.json", *record["preservedNotices"]):
        rows = [row for row in manifest if row["file"] == "licenses/" + name]
        if len(rows) != 1 or rows[0]["sha256"] != sha((notices / name).read_bytes()):
            raise RuntimeError(f"Source manifest does not bind {name}")
    if record["releaseBlocker"] is not None:
        raise RuntimeError("Clean-source record must distinguish removed PVR code from pending runtime qualification")
    print(json.dumps({"status": "PASS exact source and preserved notice verification",
        "sourceArchiveSha256": record["archive"]["sha256"], "vendoredFiles": len(actual),
        "preservedNotices": len(record["preservedNotices"]),
        "exactProjectmNoticeByteMatches": len(record["sourceNoticeByteComparisons"]),
        "strictPatchChangesSOIL2": False, "pvrCodeExcluded": True,
        "newLibraryRuntimeQualification": "pending", "releaseBlocker": record["releaseBlocker"]}, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, KeyError) as error:
        raise SystemExit(str(error)) from error
