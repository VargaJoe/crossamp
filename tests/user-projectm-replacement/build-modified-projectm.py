"""Isolated, reproducible modified projectM build; never writes canonical caches."""
import ctypes
import argparse
import difflib
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
RECIPE = Path(__file__).resolve().parent

def locate_repository():
    for candidate in (RECIPE, *RECIPE.parents):
        if (candidate / "tests/setup_visualization_backend.py").is_file():
            return candidate
    return None

def configure_locations(repository, output=None):
    global ROOT, REPO, pin, SOURCE, BUILD, INSTALL, REVISION
    REPO = Path(repository).resolve()
    requested = Path(output) if output else REPO / "build/release-readiness/user-library-proof"
    if ".." in requested.parts:
        raise RuntimeError("Proof output must not use parent-path aliases")
    requested = requested.absolute()
    for path in (requested, *requested.parents):
        if path.is_symlink() or path.is_junction():
            raise RuntimeError("Proof output may not traverse links/junctions")
    ROOT = requested.resolve()
    if not ROOT.is_relative_to(REPO / "build"):
        raise RuntimeError("Proof output must stay under the selected repository's build directory")
    spec = importlib.util.spec_from_file_location("pinned_projectm_setup", REPO / "tests/setup_visualization_backend.py")
    sys.path.insert(0, str(REPO / "tests"))
    pin = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pin)
    if ROOT.is_relative_to(pin.ROOT) or pin.ROOT.is_relative_to(ROOT):
        raise RuntimeError("Proof output must not overlap the canonical dependency cache")
    for parent, directories, filenames in os.walk(ROOT, followlinks=False):
        for name in directories + filenames:
            path = Path(parent) / name
            if path.is_symlink() or path.is_junction():
                raise RuntimeError("Existing proof descendants may not be links/junctions")
    ROOT.mkdir(parents=True, exist_ok=True)
    SOURCE = ROOT / "projectm-source"
    BUILD = ROOT / "projectm-build"
    INSTALL = ROOT / "projectm-install"
    REVISION = pin.REVISION + "+user-default-duration-37-v1"

REPO = locate_repository()
if REPO is not None:
    configure_locations(REPO)
CHANGED = "src/libprojectM/ProjectM.hpp"

def sha(data):
    return hashlib.sha256(data).hexdigest()

def file_sha(path):
    return sha(path.read_bytes())

def tree_receipt(directory):
    files = {}
    for path in sorted(directory.rglob("*")):
        if path.is_symlink() or path.is_junction():
            raise RuntimeError(f"Refusing source symlink: {path}")
        if path.is_file():
            files[path.relative_to(directory).as_posix()] = file_sha(path)
    manifest = json.dumps(files, sort_keys=True, separators=(",", ":")).encode()
    return {"files": files, "manifestSha256": sha(manifest)}

def canonical_receipt():
    return {
        "source": tree_receipt(pin.DERIVED_SOURCE),
        "archives": {item[0]: file_sha(pin.ROOT / item[0]) for item in pin.SOURCES},
        "patchSha256": file_sha(pin.PATCH),
        "sanitizerSha256": file_sha(REPO / "tests/projectm_no_pvr.py"),
        "sanitizerManifestSha256": file_sha(REPO / "tests/patches/projectm-4.1.8-no-pvr.json"),
        "dllSha256": file_sha(pin.ROOT / "install/bin/projectM-4.dll"),
        "glewDllSha256": file_sha(pin.ROOT / "install/bin/glew32.dll"),
    }

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=REPO)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.repo is None:
        raise RuntimeError("Place recipes inside the checkout/extracted source companion, or use --repo")
    configure_locations(args.repo, args.output)
    previous = ROOT / "build-proof.json"
    if previous.is_file() and json.loads(previous.read_text(encoding="utf-8")).get("baseRevision") != pin.REVISION:
        raise RuntimeError("Existing proof belongs to a historical revision; choose a fresh --output directory")
    baseline = canonical_receipt()
    (ROOT / "canonical-before.json").write_text(json.dumps(baseline, indent=2), encoding="utf-8")
    for filename, _, _, expected in pin.SOURCES:
        if file_sha(pin.ROOT / filename) != expected:
            raise RuntimeError(f"Pinned archive mismatch: {filename}")
    import projectm_no_pvr
    files = projectm_no_pvr.verify_clean_archive(pin.ROOT / pin.SOURCES[0][0])
    pin.apply_strict_patch(files)
    expected = {name: sha(data) for name, data in files.items()}
    if expected != baseline["source"]["files"]:
        raise RuntimeError("Canonical no-PVR source does not match clean archive plus verified strict patch")
    original = files[CHANGED]
    old = b"double m_presetDuration{30.0};"
    new = b"double m_presetDuration{37.0};"
    if original.count(old) != 1:
        raise RuntimeError("Unexpected preset duration source")
    files[CHANGED] = original.replace(old, new)
    patch = "".join(difflib.unified_diff(original.decode().splitlines(True), files[CHANGED].decode().splitlines(True), fromfile="a/"+CHANGED, tofile="b/"+CHANGED))
    (ROOT / "user-duration-change.patch").write_text(patch, encoding="utf-8", newline="\n")
    if SOURCE.exists():
        actual = tree_receipt(SOURCE)["files"]
        if actual != {name: sha(data) for name, data in files.items()}:
            raise RuntimeError("Existing proof source differs; preserved for inspection")
    else:
        SOURCE.mkdir()
        for name, data in files.items():
            target = SOURCE / name
            if not target.resolve().is_relative_to(SOURCE.resolve()):
                raise RuntimeError("Invalid source path")
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
    modified_source = tree_receipt(SOURCE)
    (ROOT / "modified-source.json").write_text(json.dumps(modified_source, indent=2), encoding="utf-8")
    environment = {key.upper(): value for key, value in os.environ.items()}
    configure = ["cmake", "-S", str(SOURCE), "-B", str(BUILD), "-G", "Visual Studio 17 2022", "-A", "x64", "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
        "-DCMAKE_INSTALL_PREFIX="+str(INSTALL), "-DCMAKE_PREFIX_PATH="+str(pin.ROOT/"glew-install"),
        "-DBUILD_SHARED_LIBS=ON", "-DENABLE_PLAYLIST=OFF", "-DENABLE_SDL_UI=OFF", "-DENABLE_CXX_INTERFACE=OFF",
        "-DENABLE_SYSTEM_GLM=OFF", "-DENABLE_SYSTEM_PROJECTM_EVAL=OFF", "-DENABLE_BOOST_FILESYSTEM=OFF",
        "-DENABLE_GLES=OFF", "-DBUILD_TESTING=OFF", "-DBUILD_DOCS=OFF", "-DGLEW_USE_STATIC_LIBS=OFF",
        "-DCMAKE_DISABLE_FIND_PACKAGE_Git=ON", "-DPROJECTM_VCS_VERSION="+REVISION]
    commands = [configure, ["cmake", "--build", str(BUILD), "--config", "Release", "--target", "install", "--parallel", "1", "--", "/nr:false"]]
    with (ROOT / "build.log").open("w", encoding="utf-8") as log:
        for command in commands:
            print("Running isolated", command[0], command[1], flush=True)
            log.write("COMMAND: "+subprocess.list2cmdline(command)+"\n")
            log.flush()
            result = subprocess.run(command, cwd=ROOT, env=environment, stdout=log, stderr=subprocess.STDOUT)
            if result.returncode:
                raise RuntimeError(f"Build failed: {result.returncode}; inspect isolated build.log")
    shutil.copyfile(pin.ROOT / "glew-install/bin/glew32.dll", INSTALL / "bin/glew32.dll")
    dll = INSTALL / "bin/projectM-4.dll"
    with os.add_dll_directory(str(dll.parent)):
        library = ctypes.CDLL(str(dll))
    library.projectm_get_vcs_version_string.restype = ctypes.c_void_p
    library.projectm_free_string.argtypes = [ctypes.c_void_p]
    value = library.projectm_get_vcs_version_string()
    actual_revision = ctypes.string_at(value).decode()
    library.projectm_free_string(value)
    if actual_revision != REVISION:
        raise RuntimeError("Modified DLL revision mismatch")
    after = canonical_receipt()
    (ROOT / "canonical-after-build.json").write_text(json.dumps(after, indent=2), encoding="utf-8")
    if baseline != after:
        raise RuntimeError("Canonical input changed during proof build")
    if modified_source != tree_receipt(SOURCE):
        raise RuntimeError("Modified source changed during compilation")
    report = {
        "qualification": "isolated modified Windows DLL built; rendering proof pending",
        "upstreamCommit": pin.COMMIT, "baseRevision": pin.REVISION, "actualRevision": actual_revision,
        "cleanArchiveSha256": pin.SOURCES[0][3],
        "sanitizerManifestSha256": file_sha(REPO / "tests/patches/projectm-4.1.8-no-pvr.json"),
        "change": {"path": CHANGED, "oldDefaultSeconds": 30, "newDefaultSeconds": 37,
                   "beforeSha256": sha(original), "afterSha256": sha(files[CHANGED])},
        "canonicalSourceManifestSha256": baseline["source"]["manifestSha256"],
        "modifiedSourceManifestSha256": modified_source["manifestSha256"],
        "dll": {"path": str(dll), "bytes": dll.stat().st_size, "sha256": file_sha(dll)},
        "canonicalDllSha256": baseline["dllSha256"], "canonicalUnchanged": True,
        "buildCommands": commands,
        "limits": ["Windows x64 only", "No normal application build or library changed", "Android relinking not tested", "C API behavior requires WGL probe"],
    }
    (ROOT / "build-proof.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps({"actualRevision": actual_revision, "dllSha256": report["dll"]["sha256"], "canonicalUnchanged": True}), flush=True)

if __name__ == "__main__":
    main()
