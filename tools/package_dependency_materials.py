"""Assemble dependency sources from one immutable qualified companion, offline.

This deliberately does not read the application checkout's implementation files.
The output is a dependency source/replacement kit, not an application source kit
or a claim of legal certification. Existing output files are never overwritten.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import stat
import tarfile
import zipfile


INPUT_SHA256 = "e8d4eede3e32cf4ba78d45b7b033bb1d1235f13c2ee56578a5d254da10ef92e7"
INPUT_RELATIVE = (
    "build/release-readiness/artifacts/e3d8d96557b44ae2a0d4e01a625ac7e8/"
    "CrossAmp-0.1.0-rc.2-source-companion.zip"
)
OUTPUT_RELATIVE = (
    "build/release-readiness/private-source-audit/"
    "CrossAmp-0.1.0-rc.2-dependency-materials.zip"
)
PROJECTM_ARCHIVE = "build/projectm-4.1.8/libprojectM-4.1.8-crossamp-no-pvr-v1.tar.gz"
GLEW_ARCHIVE = "build/projectm-4.1.8/glew-2.2.0.tgz"
FFMPEG_ARCHIVE = "source/materials/ffmpeg/ffmpeg-source.zip"
ANDROID_RECIPE = "tests/setup_android_visualization_backend.py"
WINDOWS_RECIPE = "tests/setup_visualization_backend.py"
NOTICE = "assets/visualizations/NOTICE.md"
SOURCE_NOTICE_MANIFEST = "assets/visualizations/licenses/SOURCE_MANIFEST.json"
LEGACY_VERSIONS = {"0.1.0-rc.2", "0.1.0-rc.3"}
OWN_NOTICE_GROUPS = {"crossamp", "pub-cross_amp", "pub-rust_lib_cross_amp", "flutter-generated"}
EXACT_FILES = {
    PROJECTM_ARCHIVE, GLEW_ARCHIVE,
    "docs/ffmpeg-source-build.md",
    "licenses/Microsoft-Visual-Cpp-Runtime-2015-2022.txt",
    "licenses/windows-crt-provenance.json",
    "tests/projectm_no_pvr.py", WINDOWS_RECIPE, ANDROID_RECIPE,
    "tests/setup-visualization-backend.ps1",
    "tests/setup-android-visualization-backend.ps1",
    "tests/run-visualization-parser-tests.ps1",
    "tests/native/visualization-parser/CMakeLists.txt",
    "tests/native/visualization-parser/diagnostics.cpp",
    "tests/native/visualization-parser/random-samplers.cpp",
    "tests/patches/README.md",
    "tests/patches/projectm-4.1.8-no-pvr.json",
    "tests/patches/projectm-4.1.8-strict-shader-errors.json",
    "tests/patches/projectm-4.1.8-strict-shader-errors.patch",
    "tools/replace_android_projectm.py", NOTICE, SOURCE_NOTICE_MANIFEST,
}
PRIVATE_PREFIXES = (
    "android/app/src/", "windows/runner/", "native/", "lib/",
    "assets/visualizations/presets/", "assets/logo", "assets/icon",
)
PRIVATE_BASENAMES = {
    "android_visualization.cpp", "visualization_renderer.cpp", "visualization_ipc.h",
    "community_pcm.h", "decoded_pcm_harness.cpp", "CrossAmp-MIT.txt", "CrossAmp-artwork.txt",
}


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def checked_name(name: str) -> str:
    # Archive paths are POSIX regardless of the host used for packaging.
    name = name.rstrip("/")
    path = PurePosixPath(name)
    if (not name or path.is_absolute() or "\\" in name or ":" in name
            or any(part in ("", ".", "..") for part in name.split("/"))):
        raise ValueError(f"Unsafe archive path: {name}")
    return name


def private_path(name: str, *, nested: bool = False) -> bool:
    name = checked_name(name)
    parts = name.split("/")
    if parts[-1] in PRIVATE_BASENAMES:
        return True
    if not nested and (name == "LICENSE" or name.startswith(PRIVATE_PREFIXES)):
        return True
    # A third-party library can itself have a lib/ or native/ directory. Check
    # product-specific path sequences at every nesting depth instead.
    joined = "/" + name.lower() + "/"
    return any(part in joined for part in (
        "/android/app/src/", "/windows/runner/", "/native/audio_engine/",
        "/native/skin_engine/", "/assets/visualizations/presets/crossamp",
    ))


def selected(name: str) -> bool:
    if private_path(name):
        return False
    if name in EXACT_FILES:
        return True
    if name.startswith("assets/visualizations/licenses/"):
        return True
    if name.startswith("notices/"):
        group = name.split("/")[1]
        return group not in OWN_NOTICE_GROUPS and not re.fullmatch(
            r"cargo-(rust_lib_cross_amp|skin_engine|ai_engine)-\d.*", group)
    if name.startswith(("source/materials/cargo/symphonia", "source/materials/ffmpeg/",
                        "source/materials/evidence/")):
        return True
    return False


def scan_archive(data: bytes, name: str, depth: int = 0) -> list[dict]:
    """Inspect the complete nested source tree, without extracting it.

    The qualified inputs have no links. Refuse links, duplicate paths and product
    paths instead of relying on extractors or only checking outer ZIP names.
    """
    if depth > 6:
        raise ValueError("Archive nesting limit exceeded")
    records = []
    members = []
    if name.endswith(".zip"):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for info in archive.infolist():
                path = checked_name(info.filename)
                if stat.S_ISLNK(info.external_attr >> 16):
                    raise ValueError(f"Archive link: {name}!{path}")
                members.append((path, not info.is_dir(), archive.read(info) if not info.is_dir() else b""))
    elif name.endswith((".tar.gz", ".tgz", ".tar.xz", ".crate")):
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as archive:
            for info in archive.getmembers():
                path = checked_name(info.name)
                if not (info.isfile() or info.isdir()):
                    raise ValueError(f"Unsupported archive member: {name}!{path}")
                members.append((path, info.isfile(), archive.extractfile(info).read() if info.isfile() else b""))
    else:
        return records
    seen = set()
    files = 0
    for path, is_file, content in members:
        if path in seen:
            raise ValueError(f"Duplicate archive path: {name}!{path}")
        seen.add(path)
        if private_path(path, nested=True):
            raise ValueError(f"Private application path in nested source: {name}!{path}")
        if is_file:
            files += 1
            records.extend(scan_archive(content, path, depth + 1))
    records.insert(0, {"archive": name, "sha256": sha256(data), "files": files,
                       "entries": len(members), "private_application_paths": 0})
    return records


def android_library_only(data: bytes, *, legacy: bool = False) -> bytes:
    """Remove the application's JNI build, keeping the library configuration exact."""
    text = data.decode("utf-8")
    removals = [
        '    renderer_build = ROOT / ABI / "np6-renderer-build"\n',
        '        run([str(cmake), "-S", str(REPO / "android/app/src/main/cpp"), "-B", str(renderer_build), *common,\n'
        '             f"-DCROSSAMP_PROJECTM_ROOT={INSTALL}"])\n'
        '        run([str(cmake), "--build", str(renderer_build), "--parallel", str(args.jobs)])\n'
        '        verify_elf(renderer_build / "libcrossamp_visualization.so", readelf)\n',
    ]
    # ZIP recipes use LF, but accept CRLF only as a complete, explicit conversion.
    text = text.replace("\r\n", "\n")
    for removal in removals:
        if text.count(removal) != 1:
            raise ValueError("Android library-only derivation no longer matches its pinned recipe")
        text = text.replace(removal, "")
    old = '    print("Compiled ARM64 projectM GLES and JNI renderer; device/GPU playback checks remain separate")'
    status = "private and excluded" if legacy else "excluded"
    new = f'    print("Compiled ARM64 projectM GLES library only; application renderer is {status}")'
    if text.count(old) != 1:
        raise ValueError("Unexpected Android build status text")
    return text.replace(old, new).encode("utf-8")


ENTRYPOINT = r'''"""Prepare/build only the supplied third-party libraries, with no app checkout."""
import argparse
import hashlib
import importlib
import json
import os
from pathlib import Path
import subprocess
import sys

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=("windows", "android"), default="windows")
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--jobs", type=int, default=4, choices=range(1, 33))
    parser.add_argument("--sdk")
    args = parser.parse_args()
    manifest = json.loads((ROOT / "DEPENDENCY_MATERIALS.json").read_text(encoding="utf-8"))
    for name, expected in manifest["files"].items():
        path = ROOT / name
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise RuntimeError("Missing or changed supplied input: " + name)
    sys.path.insert(0, str(ROOT / "tests"))
    pin = importlib.import_module("setup_visualization_backend")
    pin.ROOT.mkdir(parents=True, exist_ok=True)
    for source in pin.SOURCES:
        pin.source_archive(*source)
    pin.strict_source()
    source_hash = pin.expected_source_hash()
    print("Prepared exact dependency source tree: " + source_hash)
    if args.prepare_only:
        print("Preparation only: no compiler, application files, device, or network used.")
        return
    recipe = ROOT / "tests" / (
        "setup_android_visualization_backend.py" if args.platform == "android"
        else "setup_visualization_backend.py")
    command = [sys.executable, "-B", str(recipe), "--jobs", str(args.jobs)]
    if args.platform == "android" and args.sdk:
        command.extend(["--sdk", args.sdk])
    subprocess.run(command, cwd=ROOT, check=True, env=os.environ.copy())


if __name__ == "__main__":
    main()
'''


# Retain the exact old wording only for the historical kit recipes.
LEGACY_INTRO = """This package supplies third-party library sources, their modifications, notices,
and build/replacement utilities. CrossAmp application implementation and original
art/presets are private and are excluded. The old application MIT licence and
aggregate inventories asserting that licence are not part of this package.
Library patches and the utilities necessary to build/replace the libraries remain
available for the applicable dependency modification and replacement rights.
This does not grant a general licence over the private CrossAmp application."""

RC4_INTRO = """This package supplies third-party sources, notices, modifications and
build/replacement utilities under their applicable terms. Application code and
original art/presets are excluded. Obtain the matching CrossAmp application code
(MPL-2.0) in CrossAmp-source.zip alongside this release. The dependency kit
does not replace that archive or change any dependency's licence."""

RC5_RC6_INTRO = RC4_INTRO.replace("(MPL-2.0)", "(CrossAmp Code License 1.0)")
INTRO = RC4_INTRO.replace("(MPL-2.0)", "(CrossAmp Code License 2.0)")

README = """# CrossAmp {version} dependency source and replacement materials

{intro}
This is a bounded technical source-material audit, not legal certification.

## What is included

* Exact projectM 4.1.8 cleaned no-PVR source tarball, GLEW 2.2.0 source,
  strict-shader patch, checked derivation manifests and library build recipes.
* Exact qualified FFmpeg source ZIP, including FFmpeg, MinGW-w64, compiler-rt,
  llvm-mingw sources, build configuration, runtime notices and build recipe.
* Exact ten Symphonia 0.5.5 MPL .crate source archives and MPL text.
* Individual third-party notices. Own CrossAmp notices and generated Flutter
  aggregate notices{legacy_mit} are excluded.
* Standalone parser/regression tests needed by the Windows dependency recipe.
  They test modified libraries and do not contain the product renderer.

`DEPENDENCY_MATERIALS.json` records original and output hashes, every selected and
excluded qualified input, all recipe/notice transformations and recursive archive
inspection. Third-party source archives are copied byte for byte. No signing keys,
product renderer, Flutter UI or Rust application implementation are included.

## Build the libraries independently

Use Windows x64 Python 3.12+, a short physical extraction path, and the documented
toolchains. First verify and prepare the exact offline sources:

```powershell
python -B build_dependencies.py --prepare-only
python -B build_dependencies.py --platform windows --jobs 4
python -B build_dependencies.py --platform android --sdk "$env:LOCALAPPDATA/Android/Sdk" --jobs 4
```

Windows requires CMake 3.21+ and Visual Studio 2022 C++ x64 tools. Output:
`build/projectm-4.1.8/install/bin/projectM-4.dll` and `glew32.dll`.
Android requires NDK 27.0.12077973, CMake 3.22+ and Ninja; ARM64/API29/GLES,
shared C++ runtime and 16KiB maximum/common page sizes are retained. Output:
`build/android-projectm-4.1.8/arm64-v8a/install/lib/libprojectM-4.so`.
The Android recipe builds this library only. It does not compile the {legacy_private}JNI
renderer. The unchanged Windows recipe copies only supplied dependency materials.

Strict baseline recipes intentionally reject edited source. For your modified
library, preserve a verified baseline, copy its derived source to a separate
directory, edit that copy, and repeat the CMake configure/build commands in
`build/projectm-4.1.8/setup.log` (Windows) or
`build/android-projectm-4.1.8/setup.log` (Android), changing the source/build/install
paths to your separate directories. Keep the same C API/ABI, architecture and
dependency configuration. Do not pass modified files through baseline hash checks.
The source patches and build scripts are library material, not application source.

Extract `source/materials/ffmpeg/ffmpeg-source.zip` separately and follow its
`README.txt`; it has an independent build entrypoint and pinned toolchain. See
`docs/ffmpeg-source-build.md`. Symphonia sources are supplied in their original
crate form; no {legacy_private}Rust application build or relink is necessary for the
shared-projectM replacement route documented here.

## Windows DLL replacement

Close CrossAmp. Work in a new copy of the portable distribution, or a user-owned
copy of the installed application directory. Back up its `projectM-4.dll` and
replace that file with your interface-compatible Windows x64 build. Preserve the
shared GLEW 2.2.0 ABI (`glew32.dll`) and supported Microsoft VC++ runtime. Keep all
other application files unchanged. Start this copy and test normal audio playback,
Player -> Visualisation, pause/resume and a known working preset. A changed library
revision by itself must not be a reason to reject an otherwise compatible build.
The FFmpeg CLI is separately replaceable at `ffmpeg.exe` beside the application; preserve the
documented CLI/PCM behavior and architecture when substituting it.

## Android shared-library replacement and user signing

Build an interface-compatible ARM64 library with the Android configuration above.
Use a new APK output path and the Android SDK zipalign tool:

```powershell
python -B tools/replace_android_projectm.py --apk C:/input/CrossAmp.apk --library C:/modified/libprojectM-4.so --output C:/output/CrossAmp-user.apk --zipalign C:/Android/Sdk/build-tools/35.0.0/zipalign.exe
apksigner sign --ks C:/private/user-owned.keystore --out C:/output/CrossAmp-user-signed.apk C:/output/CrossAmp-user.apk
apksigner verify --verbose C:/output/CrossAmp-user-signed.apk
zipalign -c -P 16 -v 4 C:/output/CrossAmp-user-signed.apk
```

Use the installed SDK tools' actual paths/version. The utility changes only
`lib/arm64-v8a/libprojectM-4.so`, strips old ZIP signature entries and produces an
aligned APK. Sign with a key you own (for example, one created using `keytool
-genkeypair`); no production or test private key is supplied. Verify ELF LOAD and
RELRO alignment as well as ZIP alignment, signature and other payload hashes.
A user-signed APK cannot update a differently signed production installation.
Prefer an isolated Android user or spare device. Removing an existing install can
erase its private saved state; preserve/export it before making that decision.
Then install the user-signed APK and verify ordinary audio, PCM-dependent rendering,
pause/resume and library compatibility on the device. This assembler does not
install anything or claim a new device/runtime replacement acceptance result.

Keep the relevant dependency notices and exact source access with distributions.
Consult the supplied LGPL/GPL/MPL texts for their terms. Package content and a
passing source preparation alone do not establish every distribution obligation.
"""


def dependency_readme(version: str) -> str:
    legacy = version in LEGACY_VERSIONS
    intro = {"0.1.0-rc.4": RC4_INTRO, "0.1.0-rc.5": RC5_RC6_INTRO,
             "0.1.0-rc.6": RC5_RC6_INTRO}.get(version, INTRO)
    return README.format(version=version, intro=LEGACY_INTRO if legacy else intro,
                         legacy_mit=" containing the old own MIT grant" if legacy else "",
                         legacy_private="private " if legacy else "")


def assemble(input_path: Path, output_path: Path, *,
             expected_input_sha256: str = INPUT_SHA256,
             release_version: str = "0.1.0-rc.2") -> dict:
    if not re.fullmatch(r"[0-9a-f]{64}", expected_input_sha256):
        raise ValueError("An exact lowercase SHA256 input pin is required")
    if not re.fullmatch(r"\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?", release_version):
        raise ValueError("Invalid release version")
    input_data = input_path.read_bytes()
    if sha256(input_data) != expected_input_sha256:
        raise ValueError("Qualified input SHA256 differs; no output written")
    if output_path.exists() or input_path.resolve() == output_path.resolve():
        raise ValueError("Choose a new output path; existing files are preserved")
    payload = {}
    transformations = []
    excluded = []
    with zipfile.ZipFile(io.BytesIO(input_data)) as archive:
        if expected_input_sha256 != INPUT_SHA256 or release_version != "0.1.0-rc.2":
            assessment = json.loads(archive.read("SOURCE_ASSESSMENT.json"))
            if (assessment.get("qualification") != "qualified" or
                    assessment.get("sourceCompleteness") != "complete-audited-scope" or
                    assessment.get("blockers")):
                raise ValueError("New source companion is not qualified in the audited scope")
        seen = set()
        for info in archive.infolist():
            name = checked_name(info.filename)
            if name in seen or info.is_dir() or stat.S_ISLNK(info.external_attr >> 16):
                raise ValueError(f"Unexpected qualified input member: {name}")
            seen.add(name)
            if not selected(name):
                excluded.append(name)
                continue
            data = archive.read(info)
            original_hash = sha256(data)
            if name == ANDROID_RECIPE:
                data = android_library_only(data, legacy=release_version in LEGACY_VERSIONS)
            elif name in (NOTICE, "notices/visualizations/NOTICE.md"):
                text = data.decode().replace("\r\n", "\n")
                marker = "## CrossAmp original presets\n"
                if text.count(marker) != 1:
                    raise ValueError("Unexpected own preset notice boundary")
                data = text.split(marker)[0].rstrip().encode() + b"\n"
            elif name == SOURCE_NOTICE_MANIFEST:
                records = json.loads(data)
                records = [record for record in records
                           if record["file"].startswith("licenses/")
                           and not record["file"].endswith("/CrossAmp-MIT.txt")]
                data = (json.dumps(records, indent=2) + "\n").encode()
            if sha256(data) != original_hash:
                transformations.append({"file": name, "original_sha256": original_hash,
                                        "output_sha256": sha256(data)})
            payload[name] = data
        missing = EXACT_FILES - payload.keys()
        if missing:
            raise ValueError(f"Required dependency inputs absent: {sorted(missing)}")
    crates = [name for name in payload if name.startswith("source/materials/cargo/")]
    if len(crates) != 10 or any(not name.endswith("-0.5.5.crate") for name in crates):
        raise ValueError("Unexpected Symphonia source set")
    nested = []
    for name, data in payload.items():
        nested.extend(scan_archive(data, name))
    payload["build_dependencies.py"] = ENTRYPOINT.encode()
    payload["README.md"] = dependency_readme(release_version).encode()
    manifest = {
        "schema_version": 1,
        "kind": "dependency-sources-and-replacement-materials",
        "qualified_input": {"filename": input_path.name, "sha256": expected_input_sha256},
        "application_source": "private and excluded" if release_version in LEGACY_VERSIONS else "excluded; see CrossAmp-source.zip",
        "legal_certification": False,
        "selected_qualified_inputs": sorted(name for name in payload
                                             if name not in ("README.md", "build_dependencies.py")),
        "excluded_qualified_inputs": sorted(excluded),
        "transformations": transformations,
        "nested_archive_inspection": nested,
        "files": {name: sha256(data) for name, data in sorted(payload.items())},
    }
    payload["DEPENDENCY_MATERIALS.json"] = (json.dumps(manifest, indent=2) + "\n").encode()
    output_path.parent.mkdir(parents=True, exist_ok=True)
    # Deterministic metadata makes a repeated assembly independently comparable.
    with output_path.open("xb") as stream, zipfile.ZipFile(stream, "w", zipfile.ZIP_DEFLATED,
                                                          compresslevel=9) as output:
        for name, data in sorted(payload.items()):
            info = zipfile.ZipInfo(name, date_time=(2026, 10, 26, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o100644 << 16
            output.writestr(info, data, compresslevel=9)
    return {"path": str(output_path.resolve()), "sha256": sha256(output_path.read_bytes()),
            "bytes": output_path.stat().st_size, "files": len(payload),
            "excluded_inputs": len(excluded), "nested_archives": len(nested),
            "nested_files": sum(record["files"] for record in nested)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    root = Path(__file__).resolve().parent.parent
    parser.add_argument("--input", type=Path, default=root / INPUT_RELATIVE)
    parser.add_argument("--output", type=Path, default=root / OUTPUT_RELATIVE)
    parser.add_argument("--input-sha256", default=INPUT_SHA256,
                        help="Exact reviewed source-companion hash; defaults to frozen RC.2")
    parser.add_argument("--release-version", default="0.1.0-rc.2")
    args = parser.parse_args()
    print(json.dumps(assemble(args.input, args.output,
                             expected_input_sha256=args.input_sha256,
                             release_version=args.release_version), indent=2))


if __name__ == "__main__":
    main()
