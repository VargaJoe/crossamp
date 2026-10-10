"""Offline ARM64/GLES build of the exact already-qualified strict projectM source.

Only ignored build outputs are written. No source files are modified or fetched.
The existing Windows helper provides the checked patch derivation algorithm.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile

import setup_visualization_backend as pin

REPO = Path(__file__).resolve().parent.parent
ROOT = REPO / "build/android-projectm-4.1.8"
NDK_VERSION = "27.0.12077973"
ABI = "arm64-v8a"
API = 29
PAGE_SIZE = 16384
INSTALL = ROOT / ABI / "install"
REVISION = "4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v4"


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify_source():
    archive = pin.ROOT / pin.SOURCES[0][0]
    if not archive.is_file() or sha(archive) != pin.SOURCES[0][3]:
        raise RuntimeError("The pinned local projectM release archive is missing or changed")
    files = {}
    with tarfile.open(archive) as package:
        for member in package.getmembers():
            if member.isfile():
                name = member.name.split("/", 1)[1]
                if not (pin.DERIVED_SOURCE / name).resolve().is_relative_to(pin.DERIVED_SOURCE.resolve()):
                    raise RuntimeError("Unsafe source archive member")
                files[name] = package.extractfile(member).read()
    pin.apply_strict_patch(files)
    actual = {path.relative_to(pin.DERIVED_SOURCE).as_posix()
              for path in pin.DERIVED_SOURCE.rglob("*") if path.is_file()}
    if actual != set(files):
        raise RuntimeError("The strict derived source file set differs; source cache preserved")
    digest = hashlib.sha256()
    for name, expected in sorted(files.items()):
        if (pin.DERIVED_SOURCE / name).read_bytes() != expected:
            raise RuntimeError(f"Modified strict derived source: {name}; source cache preserved")
        digest.update(name.encode() + b"\0" + hashlib.sha256(expected).digest())
    print(f"Verified all {len(files)} pinned strict-shaders-v4 source files")
    return digest.hexdigest()


def tools(sdk_argument):
    sdk = Path(sdk_argument or os.environ.get("ANDROID_SDK_ROOT")
               or os.environ.get("ANDROID_HOME")
               or str(Path(os.environ.get("LOCALAPPDATA", "")) / "Android/Sdk"))
    ndk = sdk / "ndk" / NDK_VERSION
    properties = ndk / "source.properties"
    if not properties.is_file() or f"Pkg.Revision = {NDK_VERSION}" not in properties.read_text():
        raise RuntimeError(f"Install Android NDK {NDK_VERSION} in the Android SDK")
    cmake = sdk / "cmake/3.22.1/bin/cmake.exe"
    if not cmake.is_file():
        found = shutil.which("cmake")
        if not found:
            raise RuntimeError("CMake 3.22+ and Ninja are required")
        cmake = Path(found)
    ninja = cmake.parent / "ninja.exe"
    if not ninja.is_file():
        found = shutil.which("ninja")
        if not found:
            raise RuntimeError("Ninja is required")
        ninja = Path(found)
    readelf = ndk / "toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-readelf.exe"
    return ndk, cmake, ninja, readelf


def check_receipt(source_hash, readelf):
    receipt_path = INSTALL / "build-receipt.json"
    library = INSTALL / "lib/libprojectM-4.so"
    if not receipt_path.is_file() or not library.is_file():
        raise RuntimeError("The Android backend has not been built; run without -CheckOnly")
    receipt = json.loads(receipt_path.read_text())
    required = {"revision": REVISION, "abi": ABI, "api": API, "gles": True,
                "ndk": NDK_VERSION, "source_sha256": source_hash,
                "page_size": PAGE_SIZE, "relro_alignment_verified": True,
                "library_sha256": sha(library)}
    if any(receipt.get(key) != value for key, value in required.items()):
        raise RuntimeError("The Android strict GLES build receipt differs; existing artifacts preserved")
    verify_elf(library, readelf)
    for name, expected in receipt["headers_sha256"].items():
        if sha(INSTALL / "include" / name) != expected:
            raise RuntimeError(f"Modified installed projectM header: {name}")
    print("Verified strict projectM 4.1.8 GLES / Android ARM64 / 16 KiB ELF build receipt")


def verify_elf(library, readelf):
    info = subprocess.check_output([str(readelf), "-h", str(library)], text=True)
    if "AArch64" not in info:
        raise RuntimeError(f"{library.name} is not Android ARM64")
    headers = subprocess.check_output([str(readelf), "-lW", str(library)], text=True)
    loads = []
    for line in headers.splitlines():
        fields = line.split()
        if not fields:
            continue
        if fields[0] == "LOAD":
            alignment = int(fields[-1], 16)
            loads.append(alignment)
            if alignment < PAGE_SIZE:
                raise RuntimeError(f"{library.name} has {alignment}-byte LOAD alignment; rebuild with 16 KiB flags")
        elif fields[0] == "GNU_RELRO":
            # Official Android page-size guidance also checks the RELRO end.
            # NDK27's flexible-pages option alone only sets max-page-size.
            end = int(fields[2], 16) + int(fields[5], 16)
            if end % PAGE_SIZE:
                raise RuntimeError(f"{library.name} RELRO end is not 16 KiB aligned; enable common-page-size=16384")
    if not loads:
        raise RuntimeError(f"No ELF LOAD segments found in {library.name}")


def build(args, source_hash, ndk, cmake, ninja, readelf):
    projectm_build = ROOT / ABI / "projectm-build"
    renderer_build = ROOT / ABI / "renderer-build"
    common = ["-G", "Ninja", f"-DCMAKE_MAKE_PROGRAM={ninja}",
              f"-DCMAKE_TOOLCHAIN_FILE={ndk / 'build/cmake/android.toolchain.cmake'}",
              f"-DANDROID_ABI={ABI}", f"-DANDROID_PLATFORM=android-{API}",
              "-DANDROID_STL=c++_shared", "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON",
              "-DCMAKE_SHARED_LINKER_FLAGS=-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384",
              "-DCMAKE_BUILD_TYPE=Release"]
    configure = [str(cmake), "-S", str(pin.DERIVED_SOURCE), "-B", str(projectm_build), *common,
                 f"-DCMAKE_INSTALL_PREFIX={INSTALL}", "-DBUILD_SHARED_LIBS=ON",
                 "-DENABLE_PLAYLIST=OFF", "-DENABLE_SDL_UI=OFF", "-DENABLE_CXX_INTERFACE=OFF",
                 "-DENABLE_SYSTEM_GLM=OFF", "-DENABLE_SYSTEM_PROJECTM_EVAL=OFF",
                 "-DENABLE_BOOST_FILESYSTEM=OFF", "-DENABLE_GLES=ON", "-DENABLE_INSTALL=ON",
                 "-DBUILD_TESTING=OFF", "-DBUILD_DOCS=OFF", "-DENABLE_DEBUG_POSTFIX=OFF",
                 "-DCMAKE_DISABLE_FIND_PACKAGE_Git=ON", f"-DPROJECTM_VCS_VERSION={REVISION}"]
    environment = {key.upper(): value for key, value in os.environ.items()}
    with (ROOT / "setup.log").open("w", encoding="utf-8") as log:
        def run(command):
            log.write("COMMAND: " + subprocess.list2cmdline(command) + "\n")
            log.flush()
            result = subprocess.run(command, cwd=ROOT, env=environment,
                                    stdout=log, stderr=subprocess.STDOUT)
            if result.returncode:
                raise RuntimeError(f"Android build failed ({result.returncode}); see build/android-projectm-4.1.8/setup.log")
        run(configure)
        run([str(cmake), "--build", str(projectm_build), "--target", "install", "--parallel", str(args.jobs)])
        library = INSTALL / "lib/libprojectM-4.so"
        if not library.is_file():
            raise RuntimeError("projectM install did not produce libprojectM-4.so")
        verify_elf(library, readelf)
        # Keep corresponding source and notices available for a distribution.
        # Nothing from this ignored install tree is committed as a vendor blob.
        notices = INSTALL / "share/projectm"
        notices.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(pin.ROOT / pin.SOURCES[0][0], notices / pin.SOURCES[0][0])
        shutil.copyfile(pin.PATCH, notices / pin.PATCH.name)
        shutil.copyfile(pin.PATCH.with_suffix(".json"), notices / pin.PATCH.with_suffix(".json").name)
        for path in (REPO / "assets/visualizations/licenses").iterdir():
            if path.is_file():
                shutil.copyfile(path, notices / path.name)
        receipt = {"revision": REVISION, "abi": ABI, "api": API, "gles": True,
                   "ndk": NDK_VERSION, "source_sha256": source_hash,
                   "page_size": PAGE_SIZE, "relro_alignment_verified": True,
                   "library_sha256": sha(library),
                   "headers_sha256": {path.relative_to(INSTALL / "include").as_posix(): sha(path)
                                      for path in sorted((INSTALL / "include").rglob("*.h"))}}
        (INSTALL / "build-receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
        check_receipt(source_hash, readelf)
        run([str(cmake), "-S", str(REPO / "android/app/src/main/cpp"), "-B", str(renderer_build), *common,
             f"-DCROSSAMP_PROJECTM_ROOT={INSTALL}"])
        run([str(cmake), "--build", str(renderer_build), "--parallel", str(args.jobs)])
        verify_elf(renderer_build / "libcrossamp_visualization.so", readelf)
    print("Compiled ARM64 projectM GLES and JNI renderer; device/GPU playback checks remain separate")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk")
    parser.add_argument("--jobs", type=int, default=4, choices=range(1, 33))
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    ROOT.mkdir(parents=True, exist_ok=True)
    source_hash = verify_source()
    ndk, cmake, ninja, readelf = tools(args.sdk)
    if args.check_only:
        check_receipt(source_hash, readelf)
    else:
        build(args, source_hash, ndk, cmake, ninja, readelf)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error)) from error
