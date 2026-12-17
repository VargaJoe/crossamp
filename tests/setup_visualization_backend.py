"""Build the pinned Windows x64 projectM C API; write only ignored build artifacts."""

import argparse
import ctypes
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request
import json
import projectm_no_pvr


REPO = Path(__file__).resolve().parent.parent
ROOT = REPO / "build" / "projectm-4.1.8"
VERSION = (4, 1, 8)
COMMIT = "4967dc003e5206d7df3ff447287f7609c47d2343"
REVISION = COMMIT + "+crossamp-strict-shaders-v4-no-pvr-v1"
PATCH = REPO / "tests/patches/projectm-4.1.8-strict-shader-errors.patch"
PATCH_SHA256 = "81547abd073f59bffe276a9aea7708c0dab9a023f48ba5c931b3098f6ed3b540"
DERIVED_SOURCE = ROOT / "no-pvr-v1"
PROJECTM_BUILD = ROOT / "np6-build"
PATCHED_FILES = {
    "src/libprojectM/MilkdropPreset/FinalComposite.cpp": (
        "a01e1f60a8a8ba94bc9cd763b99e7cd6340821dba22bc4d1148c45d6a314c8ce",
        "435a653fcbdf87a7da6fcff43f92858dbd7a9c6e9ebb91daa1d35f06846da111",
    ),
    "src/libprojectM/MilkdropPreset/PerPixelMesh.cpp": (
        "00d028b8a37e47224216187ad8351fd340ad133f0ffeb5cbc6037c6615afa441",
        "b641020738122fc38d37acb4ef14aad719b4623f195da30952d04990fc548e65",
    ),
    "vendor/hlslparser/src/HLSLTokenizer.h": (
        "c19e697544e212cb9d0b742c16d3d2012dbd3a51d6598a6d0798bc8a405792f8",
        "8cffec3ab2d4dcd992e84bb9192a5bd8f8096f3e13918bdeb93211aea1cfa4b7",
    ),
    "vendor/hlslparser/src/HLSLTokenizer.cpp": (
        "b325a941b63331dcc4a122882118d7fa7461bd200828bf780bca19adfaae1638",
        "0e998fbf5f611b6777820fb9ffb400984902d0e5f4830efbf59270b1f5790dab",
    ),
    "vendor/hlslparser/src/HLSLParser.h": (
        "9ada3521ee02ea7f6fbe602f5df66853948e60731bcc57432635df9444a7872c",
        "9d8a85b8e92d294b92fb065c78f3059ce1633c79c7fb308b106917e599330efb",
    ),
    "src/libprojectM/MilkdropPreset/MilkdropShader.cpp": (
        "e1080bb9ce57d7f3d05a298dc7e51f0932ecfb265117371ad4399d56f8e43f0e",
        "e9481bf14223efa06fd0c9cd664f1c937302d92fdb2e8ac9a740b9f7bea69c20",
    ),
    "vendor/hlslparser/src/GLSLGenerator.cpp": (
        "5c7c9d85b342c4a571f605802682a5969f13f4522160aa60ce7fe75366d4af64",
        "0ea6b6db51866f4e972b904d423362037d0dc500a91c966ddd07fce62aa379a0",
    ),
    "vendor/hlslparser/src/GLSLGenerator.h": (
        "81df14e659afc4b740d4951593eeb58f15fef678abe8d88ebbb807b090da633c",
        "dff5d53b8f2f8f1f6b7c0011efeeec192fce835cd119885df02fb5f231eb1fb3",
    ),
}
SOURCES = (
    (
        "libprojectM-4.1.8-crossamp-no-pvr-v1.tar.gz",
        "libprojectM-4.1.8-crossamp-no-pvr-v1",
        "https://github.com/projectM-visualizer/projectm/releases/download/v4.1.8/libprojectM-4.1.8.tar.gz",
        "1d58c6891f60e7e8d62b0c589feddefbf24775d59b6a832257ea0896aafd74fc",
    ),
    (
        "glew-2.2.0.tgz",
        "glew-2.2.0",
        "https://github.com/nigels-com/glew/releases/download/glew-2.2.0/glew-2.2.0.tgz",
        "d4fc82893cfb00109578d0a1a2337fb8ca335b3ceccf97b97e5cc7f08e4353e1",
    ),
)


def source_archive(filename, directory, url, expected, *, extract=True):
    """Verify both the downloaded archive and existing immutable source cache."""
    archive = ROOT / filename
    if filename == SOURCES[0][0]:
        if not archive.exists():
            original = ROOT / projectm_no_pvr.ORIGINAL_ARCHIVE
            if not original.is_file():
                request = urllib.request.Request(projectm_no_pvr.ORIGINAL_URL,
                                                 headers={"User-Agent": "crossamp-projectm-build"})
                with urllib.request.urlopen(request, timeout=60) as response:
                    original_data = response.read()
                if hashlib.sha256(original_data).hexdigest() != projectm_no_pvr.ORIGINAL_SHA256:
                    raise RuntimeError("Original projectM download hash differs")
                original.write_bytes(original_data)
            projectm_no_pvr.clean_archive(original, archive)
        projectm_no_pvr.verify_clean_archive(archive)
    if archive.exists():
        data = archive.read_bytes()
    else:
        request = urllib.request.Request(url, headers={"User-Agent": "crossamp-projectm-build"})
        with urllib.request.urlopen(request, timeout=60) as response:
            data = response.read()
    actual = hashlib.sha256(data).hexdigest()
    if actual != expected:
        raise RuntimeError(f"SHA256 mismatch for {filename}: {actual}; cache preserved")
    if not archive.exists():
        archive.write_bytes(data)
    if not extract:
        # Linux builds only the verified derived tree written by strict_source().
        return
    with tarfile.open(archive) as package:
        # No cache deletion or replacement. Missing members can be recovered safely;
        # altered cached sources fail rather than silently changing the pinned build.
        missing = []
        for member in package.getmembers():
            target = (ROOT / member.name).resolve()
            if not target.is_relative_to(ROOT.resolve()) or not (
                member.name == directory or member.name.startswith(directory + "/")
            ):
                raise RuntimeError(f"Unexpected archive member: {member.name}")
            if not (member.isdir() or member.isfile()):
                raise RuntimeError(f"Unsupported archive member: {member.name}")
            if member.isfile() and target.exists():
                with package.extractfile(member) as source:
                    expected_file = hashlib.sha256(source.read()).digest()
                if not target.is_file() or hashlib.sha256(target.read_bytes()).digest() != expected_file:
                    raise RuntimeError(f"Modified source cache: {target}; cache preserved")
            elif not target.exists():
                missing.append(member)
        if missing:
            package.extractall(ROOT, members=missing, filter="data")
    print(f"Verified {filename}")


def apply_strict_patch(files):
    """Apply the small checked unified diff using exact context, without Git."""
    patch = PATCH.read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(patch).hexdigest() != PATCH_SHA256:
        raise RuntimeError("Strict-shader patch checksum differs; requalify the patch before changing the pin")
    lines = patch.decode().splitlines(keepends=True)
    index = 0
    changed = set()
    while index < len(lines):
        if not lines[index].startswith("--- a/") or not lines[index + 1].startswith("+++ b/"):
            raise RuntimeError("Unexpected strict-shader patch header")
        name = lines[index][6:].rstrip("\n")
        if lines[index + 1][6:].rstrip("\n") != name or name not in PATCHED_FILES or name in changed:
            raise RuntimeError("Unexpected strict-shader patch file")
        original = files[name]
        old_hash, new_hash = PATCHED_FILES[name]
        if hashlib.sha256(original).hexdigest() != old_hash:
            raise RuntimeError(f"Unexpected upstream patch input: {name}")
        source = original.decode().splitlines(keepends=True)
        result = []
        cursor = 0
        index += 2
        while index < len(lines) and lines[index].startswith("@@ "):
            match = re.fullmatch(r"@@ -(\d+),(\d+) \+(\d+),(\d+) @@\n", lines[index])
            if not match:
                raise RuntimeError("Unexpected strict-shader patch hunk")
            start, old_count, _, new_count = map(int, match.groups())
            if start - 1 < cursor or start - 1 > len(source):
                raise RuntimeError("Out-of-order strict-shader patch hunk")
            result.extend(source[cursor:start - 1])
            cursor = start - 1
            seen_old = seen_new = 0
            index += 1
            while index < len(lines) and not lines[index].startswith(("@@ ", "--- a/")):
                operation, content = lines[index][0], lines[index][1:]
                if operation not in " +-":
                    raise RuntimeError("Unexpected strict-shader patch operation")
                if operation in " -":
                    if cursor >= len(source) or source[cursor] != content:
                        raise RuntimeError(f"Strict-shader patch context mismatch: {name}")
                    cursor += 1
                    seen_old += 1
                if operation in " +":
                    result.append(content)
                    seen_new += 1
                index += 1
            if (seen_old, seen_new) != (old_count, new_count):
                raise RuntimeError("Strict-shader patch hunk length mismatch")
        result.extend(source[cursor:])
        patched = "".join(result).encode()
        if hashlib.sha256(patched).hexdigest() != new_hash:
            raise RuntimeError(f"Unexpected strict-shader patch output: {name}")
        files[name] = patched
        changed.add(name)
    if changed != set(PATCHED_FILES):
        raise RuntimeError("Strict-shader patch file set is incomplete")


def qualified_files():
    # Corresponding source is the clean archive; original PVR code stays private.
    projectm_no_pvr.verify_clean_archive(ROOT / SOURCES[0][0])
    files = {}
    with tarfile.open(ROOT / SOURCES[0][0]) as package:
        for member in package.getmembers():
            if member.isfile():
                name = member.name.split("/", 1)[1]
                with package.extractfile(member) as source:
                    files[name] = source.read()
    apply_strict_patch(files)
    return files


def expected_source_hash():
    digest = hashlib.sha256()
    for name, data in sorted(qualified_files().items()):
        digest.update(name.encode() + b"\0" + hashlib.sha256(data).digest())
    actual = digest.hexdigest()
    if actual != projectm_no_pvr.manifest()["strict_tree_sha256"]:
        raise RuntimeError("Strict/no-PVR source tree differs from its reviewed manifest")
    return actual


def strict_source():
    files = qualified_files()
    # Verify the whole derived cache before writing anything. Unexpected local
    # changes and extra files fail, preserving them for user inspection.
    if DERIVED_SOURCE.exists():
        for path in DERIVED_SOURCE.rglob("*"):
            if path.is_file() and path.relative_to(DERIVED_SOURCE).as_posix() not in files:
                raise RuntimeError(f"Unexpected derived source file: {path}; cache preserved")
    for name, expected in files.items():
        path = DERIVED_SOURCE / name
        if not path.resolve().is_relative_to(DERIVED_SOURCE.resolve()):
            raise RuntimeError(f"Unexpected derived source path: {name}")
        if path.exists() and (not path.is_file() or path.read_bytes() != expected):
            raise RuntimeError(f"Modified derived source cache: {path}; cache preserved")
    for name, expected in files.items():
        path = DERIVED_SOURCE / name
        if not path.exists():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(expected)
    print("Verified separate strict-shader/no-PVR derived source")


def build(jobs):
    if not shutil.which("cmake"):
        raise RuntimeError("CMake 3.21+ and Visual Studio 2022 C++ x64 tools are required")
    # Some Windows sandbox environments contain both PATH and Path. MSBuild's
    # case-insensitive environment dictionary rejects the duplicate names.
    environment = {key.upper(): value for key, value in os.environ.items()}
    environment["MSBUILDDISABLENODEREUSE"] = "1"
    common = ["-G", "Visual Studio 17 2022", "-A", "x64", "-DCMAKE_POLICY_VERSION_MINIMUM=3.5"]
    commands = [
        ["cmake", "-S", str(ROOT / "glew-2.2.0/build/cmake"), "-B", str(ROOT / "glew-build"), *common,
         "-DCMAKE_INSTALL_PREFIX=" + str(ROOT / "glew-install"), "-DBUILD_SHARED_LIBS=ON", "-DBUILD_UTILS=OFF"],
        ["cmake", "--build", str(ROOT / "glew-build"), "--config", "Release", "--target", "install", "--parallel", str(jobs), "--", "/nodeReuse:false"],
        ["cmake", "-S", str(DERIVED_SOURCE), "-B", str(PROJECTM_BUILD), *common,
         "-DCMAKE_INSTALL_PREFIX=" + str(ROOT / "install"), "-DCMAKE_PREFIX_PATH=" + str(ROOT / "glew-install"),
         "-DBUILD_SHARED_LIBS=ON", "-DENABLE_PLAYLIST=OFF", "-DENABLE_SDL_UI=OFF", "-DENABLE_CXX_INTERFACE=OFF",
         "-DENABLE_SYSTEM_GLM=OFF", "-DENABLE_SYSTEM_PROJECTM_EVAL=OFF", "-DENABLE_BOOST_FILESYSTEM=OFF",
         "-DENABLE_GLES=OFF", "-DBUILD_TESTING=OFF", "-DBUILD_DOCS=OFF", "-DGLEW_USE_STATIC_LIBS=OFF",
         "-DCMAKE_DISABLE_FIND_PACKAGE_Git=ON", "-DPROJECTM_VCS_VERSION=" + REVISION],
        ["cmake", "--build", str(PROJECTM_BUILD), "--config", "Release", "--target", "install", "--parallel", str(jobs), "--", "/nodeReuse:false"],
    ]
    with (ROOT / "setup.log").open("w", encoding="utf-8") as log:
        for command in commands:
            log.write("COMMAND: " + subprocess.list2cmdline(command) + "\n")
            log.flush()
            result = subprocess.run(command, cwd=ROOT, env=environment, stdout=log, stderr=subprocess.STDOUT)
            if result.returncode:
                raise RuntimeError(f"Build failed ({result.returncode}); see {ROOT / 'setup.log'}")
    # The helper calls glewInit() after making its WGL context current. It and
    # libprojectM must share GLEW state; separate static copies crash at creation.
    shutil.copyfile(ROOT / "glew-install/bin/glew32.dll", ROOT / "install/bin/glew32.dll")
    # Install notices beside the local dependency for packaging. The repository
    # copies retain full license text; no mutable web license is fetched here.
    shutil.copytree(REPO / "assets/visualizations/licenses", ROOT / "install/share/licenses/projectM/licenses", dirs_exist_ok=True)
    shutil.copyfile(REPO / "assets/visualizations/NOTICE.md", ROOT / "install/share/licenses/projectM/NOTICE.md")
    source_materials = ROOT / "install/share/source/projectM"
    source_archives = source_materials / "build/projectm-4.1.8"
    source_tests = source_materials / "tests"
    source_patches = source_tests / "patches"
    source_assets = source_materials / "assets/visualizations"
    for path in (source_archives, source_patches, source_assets):
        path.mkdir(parents=True, exist_ok=True)
    for filename, _, _, _ in SOURCES:
        shutil.copyfile(ROOT / filename, source_archives / filename)
    shutil.copyfile(PATCH, source_patches / PATCH.name)
    shutil.copyfile(PATCH.with_suffix(".json"), source_patches / PATCH.with_suffix(".json").name)
    shutil.copyfile(REPO / "tests/patches/README.md", source_patches / "README.md")
    shutil.copyfile(Path(__file__), source_tests / Path(__file__).name)
    shutil.copyfile(REPO / "tests/setup-visualization-backend.ps1", source_tests / "setup-visualization-backend.ps1")
    shutil.copyfile(REPO / "tests/projectm_no_pvr.py", source_tests / "projectm_no_pvr.py")
    shutil.copyfile(REPO / "tests/patches/projectm-4.1.8-no-pvr.json", source_patches / "projectm-4.1.8-no-pvr.json")
    shutil.copyfile(REPO / "tests/run-visualization-parser-tests.ps1", source_tests / "run-visualization-parser-tests.ps1")
    shutil.copytree(REPO / "tests/native/visualization-parser", source_tests / "native/visualization-parser", dirs_exist_ok=True)
    shutil.copytree(REPO / "assets/visualizations/licenses", source_assets / "licenses", dirs_exist_ok=True)
    shutil.copyfile(REPO / "assets/visualizations/NOTICE.md", source_assets / "NOTICE.md")
    strict_source()  # Build must not have changed the qualified source tree.
    receipt = {"revision": REVISION, "source_sha256": expected_source_hash(),
               "clean_archive_sha256": SOURCES[0][3], "strict_patch_sha256": PATCH_SHA256,
               "library_sha256": hashlib.sha256((ROOT / "install/bin/projectM-4.dll").read_bytes()).hexdigest(),
               "headers_sha256": {path.relative_to(ROOT / "install/include").as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
                   for path in sorted((ROOT / "install/include").rglob("*.h"))}}
    (ROOT / "install/build-receipt.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf8")


def check_library():
    dll = ROOT / "install/bin/projectM-4.dll"
    with os.add_dll_directory(str(dll.parent)):
        glew = ctypes.CDLL(str(dll.parent / "glew32.dll"))
        library = ctypes.CDLL(str(dll))
    glew.glewGetString.argtypes = [ctypes.c_uint]
    glew.glewGetString.restype = ctypes.c_char_p
    glew_version = glew.glewGetString(1).decode()  # GLEW_VERSION
    library.projectm_get_version_components.argtypes = [ctypes.POINTER(ctypes.c_int)] * 3
    library.projectm_get_version_components.restype = None
    values = [ctypes.c_int() for _ in VERSION]
    library.projectm_get_version_components(*(ctypes.byref(value) for value in values))
    actual_version = tuple(value.value for value in values)
    library.projectm_get_vcs_version_string.restype = ctypes.c_void_p
    library.projectm_free_string.argtypes = [ctypes.c_void_p]
    library.projectm_free_string.restype = None
    revision = library.projectm_get_vcs_version_string()
    try:
        actual_revision = ctypes.string_at(revision).decode()
    finally:
        library.projectm_free_string(revision)
    library.projectm_pcm_get_max_samples.restype = ctypes.c_uint
    maximum = library.projectm_pcm_get_max_samples()
    if actual_version != VERSION or actual_revision != REVISION or maximum != 576 or glew_version != "2.2.0":
        raise RuntimeError(f"Unexpected native API: projectM {actual_version}, {actual_revision}, PCM {maximum}, GLEW {glew_version}")
    print(f"projectM 4.1.8 / shared GLEW {glew_version} x64 loaded; revision {actual_revision}; PCM maximum {maximum} frames/channel")
    print("Native rendering requires the separate WGL integration smoke check.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--check-only", action="store_true", help="Only check the already-built DLL's version and C API")
    args = parser.parse_args()
    if sys.platform != "win32" or sys.version_info < (3, 12):
        raise RuntimeError("Windows x64 Python 3.12+ is required")
    if ctypes.sizeof(ctypes.c_void_p) != 8 or not 1 <= args.jobs <= 32:
        raise RuntimeError("Use x64 Python and between 1 and 32 build jobs")
    if not args.check_only:
        ROOT.mkdir(parents=True, exist_ok=True)
        for source in SOURCES:
            source_archive(*source)
        strict_source()
        build(args.jobs)
    check_library()


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, tarfile.TarError) as error:
        print(f"projectM setup error: {error}", file=sys.stderr)
        sys.exit(1)
