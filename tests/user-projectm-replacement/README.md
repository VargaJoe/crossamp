# Isolated user-modified projectM replacement proof

These recipes prepare ignored local evidence. Nothing here is a public release,
licence-compliance certification or change to the normal application. The same
recipes work in the checkout and an extracted source companion, after its strict
Windows baseline has been prepared.

The test derives a separate source tree from the checksum-verified projectM
4.1.8 archive plus the current CrossAmp strict-shaders-v4 patch. The only code
change is `src/libprojectM/ProjectM.hpp`: the default preset duration is 37 seconds
instead of 30. A separate CMake build/install prefix produces an interface-
compatible `projectM-4.dll` with a distinct `+user-default-duration-37-v1` revision.
The original source, archives, patch, projectM/GLEW DLLs and normal Windows build
are read-only inputs. Full source/hash manifests before and after the proof check
their preservation.

## Repeat

From the checkout or extracted companion root, with Windows x64 Python 3.12+,
CMake and Visual Studio 2022 C++ tools available, first prepare/check the strict
baseline with the supplied recipe:

```powershell
.\tests\setup-visualization-backend.ps1 -Jobs 1
.\tests\setup-visualization-backend.ps1 -CheckOnly
python -B tests/user-projectm-replacement/run-isolated-proof.py --ffmpeg C:/path/to/ffmpeg.exe
```

To repeat only the renderer/harness after the separate library build:

```powershell
python -B tests/user-projectm-replacement/run-isolated-proof.py --skip-library-build --ffmpeg C:/path/to/ffmpeg.exe
```

Neither recipe contains a private absolute path. They find the nearest supplied
`tests/setup_visualization_backend.py`; `--repo` selects another extracted root
explicitly. Outputs default to its `build/release-readiness/user-library-proof`.
`--output` permits another separate output directory beneath that root's `build`;
it rejects overlap with the canonical dependency cache or link/junction paths.

The companion must also include the supplied `tone.wav` test fixture, unchanged
`CrossAmp - audio chroma.milk` preset, renderer/IPC sources, existing WGL test
source, and baseline setup/archive/patch/licence materials. The packaging
selection is recorded separately; local generated reports and absolute local
runtime paths are evidence, not source-companion recipe files.

The source companion contains no FFmpeg executable. Supply a Windows executable
you have installed with `--ffmpeg`; the recipe records its SHA256 alongside the
exact decoding command. In the canonical checkout the default is the pinned
`vendor/ffmpeg/ffmpeg.exe`. Using a different decoder repeats the PCM/library
test but does not demonstrate that it matches the release's FFmpeg binary.

Run native CMake/MSBuild/WGL on the host. The Codex sandbox stalled MSBuild at
`Checking Build System`; the archived `build-stalled-msbuild-m2.log` records that
infrastructure limitation. The working recipe uses one node and `/nr:false`.
No cleanup or replacement of the canonical dependency cache is required.

## Evidence

- `build-proof.json`: source change hashes, source-tree manifest hashes, actual
  queried DLL revision, DLL SHA-256, exact CMake commands and preservation check.
- `baseline-behavior.json`: WGL C API observation of the original copied DLL's
  30-second default and unchanged setter/getter contract.
- `render-proof.json`: modified DLL's observed 37-second default, exact module
  path loaded by the owned child, real PCM and frame counters, RMS, GPU identity,
  sampled framebuffer hashes and clean helper exit.
- `proof-summary.json`: joins the above with byte-identical renderer/IPC source
  hashes, FFmpeg/WAV/decoded-payload hashes, runtime file hashes, framebuffer
  capture hashes and explicit limitations.
- `render-output/frame-a.bmp` and `frame-b.bmp`: final framebuffer captures.
- `canonical-before.json`, `canonical-after-build.json`, and
  `canonical-after-render.json`: complete canonical-source file hashes plus
  archive, patch and DLL hashes.
- `projectm-source/`, `user-duration-change.patch`, `harness/`, and both Python
  recipes: source and repeatable preparation/build/test route.

`harness/visualization_renderer.cpp` and `visualization_ipc.h` are unchanged
byte-verified copies of the app's helper source. The WGL context is extracted
unchanged from the existing random-sampler test. The new driver uses the real
shared-memory/mutex protocol, inherits only the two IPC handles, owns its child
with a kill-on-close Job Object, and never touches the ordinary app output.

The duration/revision probe runs in the harness process; module enumeration
binds the child renderer to the same exact DLL path/hash. The helper intentionally
locks its preset, so preset-duration behavior is API-observed rather than inferred
from a switching animation.

FFmpeg actually decodes the repository-generated `tone.wav` fixture, looped for
12 seconds, to stereo 48 kHz `f32le`. The driver publishes snapshots of those
decoded samples; it does not generate float sine waves or mock PCM. The original
fixture and selected preset bytes remain unchanged.

## Limits

This proves an isolated Windows x64 unchanged renderer consuming real decoded
WAV PCM with a user-modified shared library, and an observable compatible library
behavior change. It does not prove the Flutter application, Rust post-EQ lane,
native audio output, clean-user installation, portable/installer replacement,
Android replacement/alignment/signing/install/rendering, broad preset/device
compatibility, complete corresponding source or public-release qualification.
