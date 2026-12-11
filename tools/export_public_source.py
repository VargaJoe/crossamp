"""Build a history-free CrossAmp source archive from reviewed, committed blobs."""
from __future__ import annotations

import argparse
import hashlib
import io
from pathlib import Path, PurePosixPath
import re
import subprocess
import tempfile
import zipfile

from release_inventory import APPLICATION_ARCHIVE

ROOT = Path(__file__).resolve().parents[1]
DEFAULT = ROOT / "build/public-source" / APPLICATION_ARCHIVE
MANIFEST = "tools/public-source-files.txt"
APP_DIRS = {"android", "lib", "linux", "native", "rust_builder", "windows"}
PUBLIC_DOCS = {"README.md", "CONTRIBUTING.md", "HISTORY.md", "SECURITY.md",
               "docs/public-source.md", "docs/screenshots/android-player.png",
               "docs/screenshots/windows-queue.png", "docs/screenshots/windows-radio.png"}
ROOT_FILES = {".gitattributes", ".gitignore", ".metadata", "LICENSE", "NOTICE.md",
              "analysis_options.yaml", "flutter_rust_bridge.yaml", "pubspec.yaml", "pubspec.lock"}
PRIVATE = re.compile(r"(?i)(?:^|/)(?:\.env[^/]*|\.git|signing|local\.properties|key\.properties|"
                     r"google-services\.json|[^/]*\.(?:jks|keystore|pem|pfx|p12|key|clixml|log|apk|exe|zip))$")
LOCAL = re.compile(rb"(?i)(?:[A-Z]:[\\/]+(?:Users|dev)[\\/]+|/(?:Users|home)/[\w.-]+/|"
                   rb"-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----)")


def git(*args: str, data: bytes = b"") -> bytes:
    return subprocess.check_output(["git", *args], cwd=ROOT, input=data)


def check_paths(entries: dict[str, str], selected: list[str]) -> None:
    if len(set(p.casefold() for p in selected)) != len(selected):
        raise ValueError("Duplicate or case-colliding public source path")
    for path in selected:
        p = PurePosixPath(path)
        if (p.is_absolute() or ".." in p.parts or "\\" in path or ":" in path
                or str(p) != path or PRIVATE.search(path)
                or (path not in ROOT_FILES | PUBLIC_DOCS and
                    p.parts[0] not in APP_DIRS | {"assets", "licenses", "tests", "test",
                                                 "tools", "tool", "integration_test", "test_driver"})):
            raise ValueError("Unsafe or private path in public source list: " + path)
        if entries.get(path) not in {"100644", "100755"}:
            raise ValueError("Expected a committed regular file: " + path)
    needed = {p for p in entries if p.split("/")[0] in APP_DIRS | {"licenses"} or
              p.startswith("assets/visualizations/")} | ROOT_FILES | PUBLIC_DOCS | {"assets/branding/crossamp-mark.png"}
    missing = needed.difference(selected)
    if missing:
        raise ValueError("Review missing application inputs: " + ", ".join(sorted(missing)))


def check_content(path: str, data: bytes) -> None:
    if b"\0" not in data and LOCAL.search(data):
        raise ValueError("Local path or private key marker in " + path)
    if path == "LICENSE" and hashlib.sha256(data).hexdigest() != (
            "fab3dd6bdab226f1c08630b1dd917e11fcb4ec5e1e020e2c16f83a0a13863e85"):
        raise ValueError("Expected the complete Mozilla MPL 2.0 text")


def snapshot() -> bytes:
    # Pin a tree once. Never walk the working directory or include Git metadata.
    commit = git("rev-parse", "HEAD").decode().strip()
    files = {}
    for row in git("ls-tree", "-r", "-z", commit).decode().split("\0"):
        if row:
            attrs, path = row.split("\t", 1)
            mode, _, oid = attrs.split()
            files[path] = (mode, oid)
    selected = git("show", f"{commit}:{MANIFEST}").decode().splitlines()
    check_paths({p: mode for p, (mode, _) in files.items()}, selected)
    ids = "".join(files[p][1] + "\n" for p in selected)
    blobs = io.BytesIO(git("cat-file", "--batch", data=ids.encode()))
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w") as archive:
        for path in selected:
            oid, kind, size = blobs.readline().decode().split()
            if kind != "blob" or oid != files[path][1]:
                raise ValueError("Invalid source blob: " + path)
            payload = blobs.read(int(size))
            if blobs.read(1) != b"\n":
                raise ValueError("Truncated source blob: " + path)
            check_content(path, payload)
            entry = zipfile.ZipInfo(path)
            entry.create_system = 3
            entry.external_attr = int(files[path][0], 8) << 16
            archive.writestr(entry, payload)
        revision = zipfile.ZipInfo("SOURCE_REVISION")
        revision.create_system = 3
        archive.writestr(revision, commit + "\n")
    return output.getvalue()


def verify_archive(path: Path) -> None:
    expected = snapshot()
    if path.is_symlink() or path.stat().st_size != len(expected) or path.read_bytes() != expected:
        raise ValueError("Source archive differs from the exact reviewed HEAD export")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", type=Path, help="Check an existing ZIP instead of exporting")
    args = parser.parse_args()
    if args.verify:
        path = args.verify
    else:
        path = DEFAULT
        payload = snapshot()
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
            candidate = Path(tmp) / path.name
            candidate.write_bytes(payload)
            verify_archive(candidate)
            candidate.replace(path)
    verify_archive(path)
    print(f"{path.name}  SHA-256 {hashlib.sha256(path.read_bytes()).hexdigest()}")


if __name__ == "__main__":
    main()
