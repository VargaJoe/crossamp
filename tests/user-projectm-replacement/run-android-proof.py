"""Fresh Android projectM modification/build/repack/sign proof; never installs.

Reads the pinned release archive and strict patch, rather than copying a prepared
source tree. Writes only a new proof directory under the selected root's build/.
The generated key is a disposable local test key, never a release signing key.
"""
import argparse
import difflib
import hashlib
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath
import secrets
import shutil
import subprocess
import sys
import tarfile
import time
import zipfile

sys.dont_write_bytecode = True
TARGET = "lib/arm64-v8a/libprojectM-4.so"
CHANGED = "src/libprojectM/ProjectM.hpp"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def file_sha(path):
    return sha(path.read_bytes())


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def tree_hashes(directory):
    result = {}
    if not directory.exists():
        return result
    for path in sorted(directory.rglob("*")):
        if path.is_symlink() or path.is_junction():
            raise RuntimeError(f"Input tree contains a link: {path}")
        if path.is_file():
            result[path.relative_to(directory).as_posix()] = file_sha(path)
    return result


def signature_entry(name):
    return name.startswith("META-INF/") and name.upper().endswith(
        (".RSA", ".DSA", ".EC", ".SF", "MANIFEST.MF"))


def apk_payload(path):
    with zipfile.ZipFile(path) as package:
        names = package.namelist()
        if len(names) != len(set(names)):
            raise RuntimeError("APK contains duplicate entry names")
        if TARGET not in names:
            raise RuntimeError("APK lacks the required ARM64 projectM library")
        return {name: sha(package.read(name)) for name in names if not signature_entry(name)}


def locate_repo():
    for candidate in Path(__file__).resolve().parents:
        if (candidate / "tests/setup_android_visualization_backend.py").is_file():
            return candidate
    return None


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def output_location(repo, requested):
    output = Path(requested) if requested else repo / "build/pm4"
    if ".." in output.parts:
        raise RuntimeError("Output may not use parent-path aliases")
    output = output.absolute()
    for path in (output, *output.parents):
        if path.is_symlink() or path.is_junction():
            raise RuntimeError("Output may not traverse links/junctions")
    output = output.resolve()
    if not output.is_relative_to(repo / "build"):
        raise RuntimeError("Output must stay under the selected root's build directory")
    for canonical in (repo / "build/projectm-4.1.8", repo / "build/android-projectm-4.1.8"):
        if output.is_relative_to(canonical) or canonical.is_relative_to(output):
            raise RuntimeError("Output must not overlap a canonical dependency cache")
    if output.exists():
        raise RuntimeError("Choose a new output directory; existing proof output is preserved")
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=locate_repo())
    parser.add_argument("--output", type=Path)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--sdk", type=Path)
    parser.add_argument("--build-tools", default="35.0.1")
    parser.add_argument("--jobs", type=int, default=1, choices=range(1, 33))
    parser.add_argument("--prepare-only", action="store_true")
    args = parser.parse_args()
    if args.repo is None:
        raise RuntimeError("Use --repo to select the checkout/extracted companion root")
    repo = args.repo.resolve()
    output = output_location(repo, args.output)
    apk = args.apk.resolve()
    if not apk.is_file():
        raise RuntimeError("Input APK does not exist")
    if apk.is_relative_to(output):
        raise RuntimeError("Input APK must be outside the proof output")
    sys.path.insert(0, str(repo / "tests"))
    pin = load_module("setup_visualization_backend", repo / "tests/setup_visualization_backend.py")
    sys.modules["setup_visualization_backend"] = pin
    android = load_module("android_projectm_setup", repo / "tests/setup_android_visualization_backend.py")
    sdk = (args.sdk or Path(os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
                           or str(Path(os.environ.get("LOCALAPPDATA", "")) / "Android/Sdk"))).resolve()
    ndk, cmake, ninja, readelf = android.tools(str(sdk))
    build_tools = sdk / "build-tools" / args.build_tools
    zipalign, apksigner = build_tools / "zipalign.exe", build_tools / "apksigner.bat"
    keytool = shutil.which("keytool")
    if not all(path.is_file() for path in (zipalign, apksigner)) or not keytool:
        raise RuntimeError("Selected Android build-tools zipalign/apksigner and JDK keytool are required")
    archive = pin.ROOT / pin.SOURCES[0][0]
    if file_sha(archive) != pin.SOURCES[0][3] or file_sha(pin.PATCH) != pin.PATCH_SHA256:
        raise RuntimeError("Pinned archive or strict patch hash mismatch")
    payload_before = apk_payload(apk)
    input_paths = [archive, pin.PATCH, pin.PATCH.with_suffix(".json"),
                   repo / "tests/setup_visualization_backend.py",
                   repo / "tests/setup_android_visualization_backend.py",
                   repo / "tools/replace_android_projectm.py", apk]
    for optional in (pin.ROOT / "install/bin/projectM-4.dll", pin.ROOT / "install/bin/glew32.dll",
                     repo / "build/android-projectm-4.1.8/arm64-v8a/install/lib/libprojectM-4.so",
                     repo / "build/android-projectm-4.1.8/arm64-v8a/install/build-receipt.json"):
        if optional.is_file():
            input_paths.append(optional)
    input_hashes = {str(path): file_sha(path) for path in input_paths}
    canonical_before = tree_hashes(pin.DERIVED_SOURCE)
    output.mkdir(parents=True)
    write_json(output / "inputs-before.json", {"files": input_hashes, "canonicalSource": canonical_before,
                                               "apkPayload": payload_before})
    files = {}
    with tarfile.open(archive) as package:
        for member in package.getmembers():
            if not member.isfile():
                if not member.isdir():
                    raise RuntimeError("Unexpected non-file source archive entry")
                continue
            path = PurePosixPath(member.name)
            if path.is_absolute() or ".." in path.parts or len(path.parts) < 2:
                raise RuntimeError("Unsafe source archive member")
            name = PurePosixPath(*path.parts[1:]).as_posix()
            if name in files:
                raise RuntimeError("Duplicate source archive member")
            files[name] = package.extractfile(member).read()
    pin.apply_strict_patch(files)
    base_hashes = {name: sha(data) for name, data in files.items()}
    original = files[CHANGED]
    old = b"double m_presetDuration{30.0};"
    new = b"double m_presetDuration{37.0}; // User replacement proof: default changed from 30 seconds."
    if original.count(old) != 1:
        raise RuntimeError("Unexpected preset-duration source")
    files[CHANGED] = original.replace(old, new)
    patch = "".join(difflib.unified_diff(original.decode().splitlines(True),
                    files[CHANGED].decode().splitlines(True), fromfile="a/" + CHANGED, tofile="b/" + CHANGED))
    (output / "user-duration-change.patch").write_text(patch, encoding="utf-8", newline="\n")
    source, build, install = output / "src", output / "bld", output / "install"
    source.mkdir()
    for name, data in files.items():
        target = source / name
        if not target.resolve().is_relative_to(source):
            raise RuntimeError("Unsafe derived source path")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    modified_hashes = tree_hashes(source)
    revision = pin.REVISION + "+user-default-duration-37-v1"
    configure = [str(cmake), "-S", str(source), "-B", str(build), "-G", "Ninja",
        f"-DCMAKE_MAKE_PROGRAM={ninja}", f"-DCMAKE_TOOLCHAIN_FILE={ndk / 'build/cmake/android.toolchain.cmake'}",
        f"-DANDROID_ABI={android.ABI}", f"-DANDROID_PLATFORM=android-{android.API}", "-DANDROID_STL=c++_shared",
        "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON",
        "-DCMAKE_SHARED_LINKER_FLAGS=-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384",
        "-DCMAKE_BUILD_TYPE=Release", f"-DCMAKE_INSTALL_PREFIX={install}", "-DBUILD_SHARED_LIBS=ON",
        "-DENABLE_PLAYLIST=OFF", "-DENABLE_SDL_UI=OFF", "-DENABLE_CXX_INTERFACE=OFF",
        "-DENABLE_SYSTEM_GLM=OFF", "-DENABLE_SYSTEM_PROJECTM_EVAL=OFF", "-DENABLE_BOOST_FILESYSTEM=OFF",
        "-DENABLE_GLES=ON", "-DENABLE_INSTALL=ON", "-DBUILD_TESTING=OFF", "-DBUILD_DOCS=OFF",
        "-DENABLE_DEBUG_POSTFIX=OFF", "-DCMAKE_DISABLE_FIND_PACKAGE_Git=ON", f"-DPROJECTM_VCS_VERSION={revision}"]
    commands = [configure, [str(cmake), "--build", str(build), "--target", "install", "--parallel", str(args.jobs)]]
    preparation = {"status": "prepared only" if args.prepare_only else "prepared; build pending",
        "sourceDerivedFromVerifiedArchive": True, "copiedPreparedSourceOrBuildCache": False,
        "sourceFiles": len(files), "baseSourceFilesSha256": base_hashes,
        "modifiedSourceFilesSha256": modified_hashes, "revisionRequested": revision,
        "sourceArchiveSha256": file_sha(archive), "strictPatchSha256": file_sha(pin.PATCH),
        "change": {"path": CHANGED, "oldDefaultSeconds": 30, "newDefaultSeconds": 37,
                   "beforeSha256": sha(original), "afterSha256": sha(files[CHANGED])},
        "ndk": android.NDK_VERSION, "abi": android.ABI, "api": android.API,
        "pageSize": android.PAGE_SIZE, "buildTools": args.build_tools, "buildCommands": commands}
    write_json(output / "preparation.json", preparation)
    if args.prepare_only:
        print(json.dumps({"status": "prepared; no compiler invoked", "output": str(output), "sourceFiles": len(files)}))
        return
    environment = {key.upper(): value for key, value in os.environ.items()}
    command_receipts = []
    started = time.monotonic()
    with (output / "commands.log").open("w", encoding="utf-8") as log:
        def run(command):
            print("Running", Path(command[0]).name, command[1], flush=True)
            log.write("COMMAND: " + subprocess.list2cmdline(command) + "\n")
            log.flush()
            result = subprocess.run(command, cwd=output, env=environment, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, text=True, errors="replace")
            log.write(result.stdout + "\n")
            log.flush()
            command_receipts.append({"command": command, "exitCode": result.returncode})
            write_json(output / "commands.json", command_receipts)
            if result.returncode:
                raise RuntimeError(f"Command failed ({result.returncode}); see {output / 'commands.log'}")
            return result.stdout
        for command in commands:
            run(command)
        library = install / "lib/libprojectM-4.so"
        android.verify_elf(library, readelf)
        elf_headers = run([str(readelf), "-h", "-lW", str(library)])
        (output / "elf-headers.txt").write_text(elf_headers, encoding="utf-8")
        if revision.encode() + b"\0" not in library.read_bytes():
            raise RuntimeError("Requested modified revision absent from the rebuilt library")
        exports = run([str(readelf), "--dyn-syms", "--wide", str(library)])
        for symbol in ("projectm_create", "projectm_get_preset_duration", "projectm_set_preset_duration",
                       "projectm_get_vcs_version_string", "projectm_pcm_add_float"):
            if symbol not in exports:
                raise RuntimeError(f"Missing required shared-library API export: {symbol}")
        aligned, signed = output / "user-aligned.apk", output / "user-signed.apk"
        run([sys.executable, "-B", str(repo / "tools/replace_android_projectm.py"), "--apk", str(apk),
             "--library", str(library), "--output", str(aligned), "--zipalign", str(zipalign)])
        key = output / "disposable-user-test-key.p12"
        environment["CROSSAMP_PROOF_STORE_PASSWORD"] = secrets.token_hex(24)
        run([keytool, "-genkeypair", "-noprompt", "-keystore", str(key), "-storetype", "PKCS12",
             "-storepass:env", "CROSSAMP_PROOF_STORE_PASSWORD", "-keypass:env", "CROSSAMP_PROOF_STORE_PASSWORD",
             "-alias", "crossamp-user-replacement-test", "-keyalg", "RSA", "-keysize", "2048",
             "-sigalg", "SHA256withRSA", "-validity", "2", "-dname", "CN=CrossAmp User Replacement Test"])
        run([str(apksigner), "sign", "--ks", str(key), "--ks-key-alias", "crossamp-user-replacement-test",
             "--ks-pass", "env:CROSSAMP_PROOF_STORE_PASSWORD", "--key-pass", "env:CROSSAMP_PROOF_STORE_PASSWORD",
             "--out", str(signed), str(aligned)])
        verify_signing = run([str(apksigner), "verify", "--verbose", "--print-certs", str(signed)])
        (output / "signature-verification.txt").write_text(verify_signing, encoding="utf-8")
        verify_alignment = run([str(zipalign), "-c", "-P", "16", "-v", "4", str(signed)])
        (output / "alignment-verification.txt").write_text(verify_alignment, encoding="utf-8")
    payload_after = apk_payload(signed)
    expected = dict(payload_before)
    expected[TARGET] = file_sha(library)
    if expected != payload_after:
        raise RuntimeError("Repacked APK changed an unexpected non-signature payload entry")
    if payload_before[TARGET] == payload_after[TARGET]:
        raise RuntimeError("Replacement library did not change")
    after = {str(path): file_sha(path) for path in input_paths}
    canonical_after = tree_hashes(pin.DERIVED_SOURCE)
    write_json(output / "inputs-after.json", {"files": after, "canonicalSource": canonical_after,
                                              "apkPayload": apk_payload(apk)})
    if after != input_hashes or canonical_before != canonical_after or tree_hashes(source) != modified_hashes:
        raise RuntimeError("A preserved input or the source tree changed during the proof")
    receipt = {"status": "PASS: fresh modified Android library build, ELF, replacement, alignment and disposable-key signing",
        "elapsedSeconds": round(time.monotonic() - started, 2),
        "sourceArchiveSha256": file_sha(archive), "strictPatchSha256": file_sha(pin.PATCH),
        "revisionInBinary": revision, "revisionRuntimeQueried": False, "change": preparation["change"],
        "ndk": android.NDK_VERSION, "abi": android.ABI, "api": android.API, "gles": True,
        "pageSize": android.PAGE_SIZE, "elfLoadAndRelroAlignmentVerified": True,
        "library": {"path": str(library), "bytes": library.stat().st_size, "sha256": file_sha(library)},
        "originalApk": {"path": str(apk), "bytes": apk.stat().st_size, "sha256": file_sha(apk)},
        "signedApk": {"path": str(signed), "bytes": signed.stat().st_size, "sha256": file_sha(signed)},
        "originalLibrarySha256": payload_before[TARGET], "changedPayloadEntry": TARGET,
        "unchangedPayloadEntries": len(payload_before) - 1, "inputHashesUnchanged": True,
        "canonicalSourceUnchanged": True, "sourceTreeUnchangedDuringBuild": True,
        "signingKey": "new disposable local RSA test key; password not persisted; no production key read",
        "zipalign16KiBPassedAfterSigning": True, "signatureVerified": True,
        "installed": False, "deviceAccessPerformed": False,
        "limits": ["No Android runtime/API behavior, installation, GPU rendering, decoded-PCM or acoustic proof",
                   "A new test signature cannot update a differently signed installed app",
                   "No production signing key, uninstall, app-data read or app-data clear used",
                   "Build/replacement evidence is not complete corresponding-source or public-release qualification"]}
    write_json(output / "proof-summary.json", receipt)
    print(json.dumps(receipt, indent=2), flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        raise SystemExit(str(error)) from error
