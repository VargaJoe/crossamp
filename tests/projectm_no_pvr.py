"""Derive the approved PVR-free projectM source without redistributing removed code.

Only exact, original projectM 4.1.8 bytes are accepted. Apply the independent
strict-shader patch *after* sanitize(). The recipe retains line numbers and tiny
declaration anchors, never a deletion patch containing the removed implementation.
"""

import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import tarfile


MANIFEST = Path(__file__).resolve().parent / "patches/projectm-4.1.8-no-pvr.json"
MANIFEST_SHA256 = "741293510377378258e8eb96ca09762eebdd8be6836b7e796e3684006dc373c3"
ORIGINAL_ARCHIVE = "libprojectM-4.1.8.tar.gz"
ORIGINAL_URL = "https://github.com/projectM-visualizer/projectm/releases/download/v4.1.8/libprojectM-4.1.8.tar.gz"
ORIGINAL_SHA256 = "f72135e8b8e5fd807f908537255b41ac7ba4830309265e830cb756535487239e"
PREFIX = "vendor/SOIL2/"

# Inclusive original-source line ranges. Exact whole-tree and per-file hashes
# make these coordinates fail closed on source drift or a partially applied edit.
REMOVALS = {
    "CMakeLists.txt": ((9, 9), (20, 21)),
    "SOIL2.c": ((81, 89), (104, 106), (119, 119), (175, 178), (182, 186), (396, 405),
                (532, 543), (1007, 1016), (1111, 1122),
                (2286, 2602), (2880, 2925)),
    "SOIL2.h": ((99, 99), (113, 113), (470, 484)),
    "stb_image.h": ((513, 515), (906, 910), (998, 1000), (6375, 6378)),
    "stbi_ext.h": ((15, 15),),
    "stbi_ext_c.h": ((28, 30),),
}
# Correct upstream copy/paste labels on retained ETC1 operations. This does not
# alter their decoding/upload logic or the existing non-PVR enum values.
REPLACEMENTS = {
    "SOIL2.c": {2712: b'\t\tresult_string_pointer = "Can not find ETC1 file";\n'},
    "SOIL2.h": {
        485: b"/** Loads the ETC1 texture directly to the GPU memory ( if supported ) */\n",
        490: b"/** Loads the ETC1 texture directly to the GPU memory ( if supported ) */\n",
    },
}


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def manifest():
    data = MANIFEST.read_bytes()
    if sha256(data) != MANIFEST_SHA256:
        raise RuntimeError("PVR-removal manifest checksum differs; requalify the recipe")
    return json.loads(data)


def tree_sha256(files):
    """SHA256 of sorted compact UTF-8 JSON mapping relative path to file SHA256."""
    hashes = {name: sha256(data) for name, data in files.items()}
    return sha256(json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode())


def _validate_tree(files, pin):
    for name, data in files.items():
        if not isinstance(name, str) or not isinstance(data, bytes):
            raise RuntimeError("Invalid projectM source dictionary entry")
        path = PurePosixPath(name)
        if (path.is_absolute() or not path.parts
                or any(part in (".", "..") for part in name.split("/"))
                or "\\" in name or ":" in name or "//" in name):
            raise RuntimeError("Invalid projectM source dictionary entry")
    if len(files) != pin["file_count"] or tree_sha256(files) != pin["tree_sha256"]:
        raise RuntimeError("Unexpected projectM source tree; changed, extra or partial input")


def _assert_no_pvr(files):
    for name, data in files.items():
        if name.startswith(PREFIX) and (b"pvr" in data.lower() or "pvr" in name.lower()):
            raise RuntimeError(f"PVR source survived sanitization: {name}")


def sanitize(files):
    """Return a new clean dict; reject changed, clean, patched or partial input."""
    pins = manifest()
    _validate_tree(files, pins["source_archive"])
    result = files.copy()
    for record in pins["files"]:
        name = record["file"]
        if sha256(files[name]) != record["original_sha256"]:
            raise RuntimeError(f"Unexpected PVR-removal input: {name}")
        if record["action"] == "delete":
            del result[name]
            continue
        short = name.removeprefix(PREFIX)
        lines = files[name].splitlines(keepends=True)
        removed = {line for start, end in REMOVALS[short] for line in range(start, end + 1)}
        replacements = REPLACEMENTS.get(short, {})
        result[name] = b"".join(replacements.get(number, line)
                                for number, line in enumerate(lines, 1)
                                if number not in removed)
        if sha256(result[name]) != record["sanitized_sha256"]:
            raise RuntimeError(f"Unexpected PVR-removal output: {name}")
    _assert_no_pvr(result)
    _validate_tree(result, pins["cleaned_archive"])
    return result


def _read_archive(path, pin):
    data = Path(path).read_bytes()
    if sha256(data) != pin["sha256"]:
        raise RuntimeError(f"Archive checksum mismatch: {Path(path).name}")
    files, seen = {}, set()
    root = pin["directory"]
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as package:
        for member in package.getmembers():
            name = member.name
            parts = name.split("/")
            if (name in seen or not parts or parts[0] != root
                    or any(part in ("", ".", "..") for part in parts)
                    or "\\" in name or ":" in name
                    or not (member.isfile() or member.isdir())):
                raise RuntimeError(f"Unsafe or duplicate archive entry: {name}")
            seen.add(name)
            if member.isfile():
                if len(parts) < 2:
                    raise RuntimeError("Archive root may not be a file")
                with package.extractfile(member) as source:
                    files["/".join(parts[1:])] = source.read()
    _validate_tree(files, pin)
    return files


def verify_clean_archive(path):
    """Return verified clean source bytes without extracting anything to disk."""
    files = _read_archive(path, manifest()["cleaned_archive"])
    _assert_no_pvr(files)
    return files


def _archive_bytes(files, directory):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.PAX_FORMAT) as package:
        for name in sorted(files):
            member = tarfile.TarInfo(directory + "/" + name)
            member.size = len(files[name])
            member.mode = 0o644
            member.uid = member.gid = member.mtime = 0
            member.uname = member.gname = ""
            package.addfile(member, io.BytesIO(files[name]))
    output = io.BytesIO()
    with gzip.GzipFile(filename="", fileobj=output, mode="wb", compresslevel=9, mtime=0) as stream:
        stream.write(raw.getvalue())
    return output.getvalue()


def clean_archive(original_path, output_path):
    """Write/verify one deterministic clean archive and return its provenance receipt.

    Existing changed output and the original archive are preserved on failure.
    The original archive is only an input; it is never copied to the output.
    """
    pins = manifest()
    original_path, output_path = Path(original_path), Path(output_path)
    if original_path.resolve() == output_path.resolve():
        raise RuntimeError("Clean archive output may not replace the original archive")
    files = sanitize(_read_archive(original_path, pins["source_archive"]))
    data = _archive_bytes(files, pins["cleaned_archive"]["directory"])
    if sha256(data) != pins["cleaned_archive"]["sha256"]:
        raise RuntimeError("Deterministic clean archive checksum differs")
    if output_path.exists():
        if output_path.read_bytes() != data:
            raise RuntimeError("Existing clean archive changed; preserved for inspection")
    else:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_bytes(data)
    verify_clean_archive(output_path)
    return {key: pins[key] for key in ("identity", "upstream_commit", "source_archive",
                                      "cleaned_archive", "authorization", "files")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original_archive", type=Path)
    parser.add_argument("cleaned_archive", type=Path)
    args = parser.parse_args()
    print(json.dumps(clean_archive(args.original_archive, args.cleaned_archive), indent=2))


if __name__ == "__main__":
    main()
