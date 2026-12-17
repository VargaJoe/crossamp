"""Rebuild isolated unchanged renderer, decode real WAV, verify modified DLL render."""
import argparse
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

REPO = locate_repository()

def configure_locations(repository, output=None):
    global ROOT, REPO, SOURCE, BUILD, RUNTIME, BASELINE, INSTALL, GLEW
    REPO = Path(repository).resolve()
    requested = Path(output) if output else REPO / "build/release-readiness/user-library-proof"
    if ".." in requested.parts:
        raise RuntimeError("Proof output must not use parent-path aliases")
    requested = requested.absolute()
    for path in (requested, *requested.parents):
        if path.is_symlink() or path.is_junction():
            raise RuntimeError("Proof output may not traverse links/junctions")
    ROOT = requested.resolve()
    canonical = REPO / "build/projectm-4.1.8"
    if not ROOT.is_relative_to(REPO / "build") or ROOT.is_relative_to(canonical) or canonical.is_relative_to(ROOT):
        raise RuntimeError("Proof output must remain in build, separately from canonical projectM")
    for parent, directories, filenames in os.walk(ROOT, followlinks=False):
        for name in directories + filenames:
            path = Path(parent) / name
            if path.is_symlink() or path.is_junction():
                raise RuntimeError("Existing proof descendants may not be links/junctions")
    ROOT.mkdir(parents=True, exist_ok=True)
    SOURCE = ROOT / "harness"
    BUILD = ROOT / "harness-build"
    RUNTIME = ROOT / "runtime"
    BASELINE = ROOT / "baseline-runtime"
    INSTALL = ROOT / "projectm-install"
    GLEW = canonical / "glew-install"

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def copy_verified(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    before = digest(source)
    if source.resolve() != destination.resolve():
        shutil.copyfile(source, destination)
    if digest(destination) != before or digest(source) != before:
        raise RuntimeError(f"Copy verification failed: {source}")
    return {"source": str(source), "sha256": before, "copy": str(destination)}

def run(command, log, *, timeout=180):
    environment = {key.upper(): value for key, value in os.environ.items()}
    with log.open("w", encoding="utf-8") as output:
        output.write("COMMAND: "+subprocess.list2cmdline(command)+"\n")
        output.flush()
        result = subprocess.run(command, cwd=ROOT, env=environment, stdout=output, stderr=subprocess.STDOUT, timeout=timeout)
    if result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}); inspect {log}")

def harness(command, output, timeout=40):
    result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8", timeout=timeout)
    output.with_suffix(".stderr.log").write_text(result.stderr, encoding="utf-8")
    output.write_text(result.stdout, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(f"Harness failed ({result.returncode}): {result.stderr}")
    return json.loads(result.stdout)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--skip-library-build", action="store_true")
    parser.add_argument("--repo", type=Path, default=REPO)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--ffmpeg", type=Path,
                        help="Existing Windows FFmpeg executable; required when the extracted companion has no vendor binary")
    args = parser.parse_args()
    if args.repo is None:
        raise RuntimeError("Place recipes inside the checkout/extracted source companion, or use --repo")
    configure_locations(args.repo, args.output)
    if not args.skip_library_build:
        result = subprocess.run([sys.executable, "-B", str(RECIPE / "build-modified-projectm.py"), "--repo", str(REPO), "--output", str(ROOT)], cwd=ROOT)
        if result.returncode:
            raise RuntimeError("Modified library build failed")
    build = json.loads((ROOT / "build-proof.json").read_text(encoding="utf-8"))
    sys.path.insert(0, str(REPO / "tests"))
    spec = importlib.util.spec_from_file_location("current_projectm_pin", REPO / "tests/setup_visualization_backend.py")
    pin = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pin)
    if build['baseRevision'] != pin.REVISION or build.get('cleanArchiveSha256') != pin.SOURCES[0][3]:
        raise RuntimeError('Historical library proof cannot qualify the current no-PVR source; use a fresh proof output')
    if digest(INSTALL / "bin/projectM-4.dll") != build["dll"]["sha256"]:
        raise RuntimeError("Modified DLL changed since build proof")
    copies = []
    for filename in ("CMakeLists.txt", "decoded_pcm_harness.cpp"):
        copy_verified(RECIPE / "harness" / filename, SOURCE / filename)
    for filename in ("visualization_renderer.cpp", "visualization_ipc.h"):
        copies.append(copy_verified(REPO / "windows/runner" / filename, SOURCE / filename))
    wgl_source = REPO / "tests/native/visualization-parser/random-samplers.cpp"
    text = wgl_source.read_text(encoding="utf-8")
    context = text[text.index("struct Context {"):text.index("struct Engine {")]
    (SOURCE / "wgl_probe.hpp").write_text(context, encoding="utf-8", newline="\n")
    commands = [
        ["cmake", "-S", str(SOURCE), "-B", str(BUILD), "-G", "Visual Studio 17 2022", "-A", "x64", "-DPROJECTM_ROOT="+str(INSTALL), "-DGLEW_ROOT="+str(GLEW)],
        ["cmake", "--build", str(BUILD), "--config", "Release", "--parallel", "1", "--", "/nr:false"],
    ]
    for number, command in enumerate(commands):
        run(command, ROOT / f"harness-build-{number}.log")
    for name in ("isolated_renderer.exe", "decoded_pcm_harness.exe"):
        copy_verified(BUILD / "Release" / name, RUNTIME / name)
    for name in ("projectM-4.dll", "glew32.dll"):
        copy_verified(INSTALL / "bin" / name, RUNTIME / name)
    copy_verified(RUNTIME / "decoded_pcm_harness.exe", BASELINE / "decoded_pcm_harness.exe")
    for name in ("projectM-4.dll", "glew32.dll"):
        copy_verified(REPO / "build/projectm-4.1.8/install/bin" / name, BASELINE / name)
    baseline = harness([str(BASELINE / "decoded_pcm_harness.exe"), "--probe-only"], ROOT / "baseline-behavior.json")
    if baseline["behaviorProbe"]["initialPresetDurationSeconds"] != 30 or baseline["behaviorProbe"]["actualRevision"] != build["baseRevision"]:
        raise RuntimeError("Canonical copied DLL behavior/revision differs from strict-v4 baseline")
    fixture = REPO / "native/audio_engine/tests/fixtures/tone.wav"
    decoded = ROOT / "decoded-tone.f32le"
    ffmpeg = (args.ffmpeg or REPO / "vendor/ffmpeg/ffmpeg.exe").resolve()
    if not ffmpeg.is_file():
        raise RuntimeError("FFmpeg is absent; supply an existing Windows executable with --ffmpeg. It is not bundled in the source companion.")
    decode_command = [str(ffmpeg), "-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-stream_loop", "-1", "-i", str(fixture), "-t", "12", "-ar", "48000", "-ac", "2", "-f", "f32le", str(decoded)]
    run(decode_command, ROOT / "decode.log")
    preset_source = REPO / "assets/visualizations/presets/CrossAmp - audio chroma.milk"
    preset = ROOT / "presets" / preset_source.name
    preset_copy = copy_verified(preset_source, preset)
    render_command = [str(RUNTIME / "decoded_pcm_harness.exe"), str(preset), str(decoded), str(ROOT / "render-output")]
    rendered = harness(render_command, ROOT / "render-proof.json", timeout=50)
    probe = rendered["behaviorProbe"]
    loaded = Path(rendered["renderer"]["loadedDllPath"])
    if (probe["actualRevision"] != build["actualRevision"] or probe["initialPresetDurationSeconds"] != 37 or digest(loaded) != build["dll"]["sha256"]):
        raise RuntimeError("Renderer DLL path/hash/probed revision/default binding failed")
    captures = []
    for filename in ("frame-a.bmp", "frame-b.bmp"):
        path = ROOT / "render-output" / filename
        captures.append({"file": str(path), "sha256": digest(path), "bytes": path.stat().st_size})
    if captures[0]["sha256"] == captures[1]["sha256"]:
        raise RuntimeError("Framebuffer captures are identical")
    spec = importlib.util.spec_from_file_location("proof_build", RECIPE / "build-modified-projectm.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.configure_locations(REPO, ROOT)
    final = module.canonical_receipt()
    original = json.loads((ROOT / "canonical-before.json").read_text(encoding="utf-8"))
    (ROOT / "canonical-after-render.json").write_text(json.dumps(final, indent=2), encoding="utf-8")
    if final != original:
        raise RuntimeError("Canonical library/source/archive/patch changed during isolated render proof")
    if module.tree_receipt(ROOT / "projectm-source") != json.loads((ROOT / "modified-source.json").read_text(encoding="utf-8")):
        raise RuntimeError("Modified build source changed after compilation")
    report = {
        "qualification": "PASS: Windows x64 isolated unchanged renderer + real FFmpeg-decoded WAV PCM using a user-modified projectM DLL",
        "build": build,
        "baselineBehavior": baseline,
        "modifiedBehaviorAndRender": rendered,
        "rendererSourceCopies": copies,
        "wglProbeSource": {"file": str(wgl_source), "sha256": digest(wgl_source), "extractedContextSha256": digest(SOURCE / "wgl_probe.hpp")},
        "harnessSourceSha256": digest(SOURCE / "decoded_pcm_harness.cpp"),
        "recipeSha256": {name: digest(RECIPE / name) for name in ("build-modified-projectm.py", "run-isolated-proof.py", "harness/CMakeLists.txt", "harness/decoded_pcm_harness.cpp")},
        "runtime": {name: digest(RUNTIME / name) for name in ("isolated_renderer.exe", "decoded_pcm_harness.exe", "projectM-4.dll", "glew32.dll")},
        "decodedFixture": {"source": str(fixture), "sourceSha256": digest(fixture), "ffmpegSha256": digest(ffmpeg), "decodedSha256": digest(decoded), "decodedBytes": decoded.stat().st_size, "decodeCommand": decode_command},
        "preset": preset_copy,
        "framebufferCaptures": captures,
        "commands": commands + [render_command],
        "canonicalUnchanged": True,
        "limits": [
            "The WGL behavior probe reads the 37-second default and revision in the harness process; the helper module enumeration binds rendering to the same exact DLL path/hash.",
            "PCM is real FFmpeg decoding of a repository-generated tone.wav test fixture, looped by FFmpeg for 12 seconds; it is not a mock float generator.",
            "The unchanged helper intentionally locks its preset; the duration default change is API-observed, not inferred from preset switching.",
            "No Flutter application, Rust post-EQ lane, native audio output, normal portable/installer package, clean-user installation or Android relinking proof.",
            "No broader preset/device compatibility or release qualification implied.",
        ],
    }
    (ROOT / "proof-summary.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps({"qualification": report["qualification"], "frames": rendered["renderer"]["finalFrames"], "pcmFrames": rendered["renderer"]["finalPcmFrames"], "hashes": rendered["renderer"]["distinctFramebufferHashes"], "actualRevision": probe["actualRevision"], "canonicalUnchanged": True}), flush=True)

if __name__ == "__main__":
    main()
