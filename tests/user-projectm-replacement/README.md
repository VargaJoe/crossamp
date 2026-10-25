# Isolated user-modified projectM replacement proof

These recipes prepare ignored local evidence. Nothing here is a public release,
licence-compliance certification or change to the normal application. The Windows
recipes work in the checkout and an extracted source companion, after its strict
Windows baseline has been prepared. The Android recipe below derives its own
source directly from the pinned archive.

The test derives a separate source tree from the checksum-verified projectM
4.1.8 clean no-PVR archive plus the independent CrossAmp strict-shaders-v4 patch.
The sanitizer checks the complete clean archive and provenance before modification;
the resulting base revision ends in `+crossamp-strict-shaders-v4-no-pvr-v1`. The only code
change is `src/libprojectM/ProjectM.hpp`: the default preset duration is 37 seconds
instead of 30. A separate CMake build/install prefix produces an interface-
compatible `projectM-4.dll` with a distinct `+user-default-duration-37-v1` revision.
The canonical clean source, supplied archives, patch, projectM/GLEW DLLs and normal Windows build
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

## Windows proof limits

This proves an isolated Windows x64 unchanged renderer consuming real decoded
WAV PCM with a user-modified shared library, and an observable compatible library
behavior change. It does not prove the Flutter application, Rust post-EQ lane,
native audio output, clean-user installation, portable/installer replacement,
Android replacement/alignment/signing/install/rendering, broad preset/device
compatibility, complete corresponding source or public-release qualification.

## Android fresh-source build and signed replacement

`run-android-proof.py` is a separate Android route. It reads and hash-checks the
supplied clean no-PVR projectM archive and strict patch, derives all sources into a
new directory, and applies a marked 30-to-37-second default-duration change. It
does not need the Windows baseline DLL, a prepared source tree or an Android
build cache. The clean archive is `libprojectM-4.1.8-crossamp-no-pvr-v1.tar.gz`; the original
archive and removed PVR implementation are not distributed. The supplied sanitizer
and origin-hash manifest verify the complete 666-file input without needing the
original archive. The pinned archives must be at the supplied
`build/projectm-4.1.8/` paths; missing inputs are an error, never a download.

Install the Android SDK, NDK `27.0.12077973`, CMake `3.22.1`, build-tools `35.0.1`
and a JDK exposing `keytool` on PATH. Then run from the checkout or extracted
companion root, using an APK you have received or built:

```powershell
python -B tests/user-projectm-replacement/run-android-proof.py --apk C:/path/CrossAmp.apk --output build/android-user-proof --jobs 1
```

Use `--sdk` for a non-default Android SDK. Each run requires a **new** output
directory beneath the selected root's `build/`; canonical dependency trees,
links/junctions, existing proof outputs and path traversal are rejected. A
`--prepare-only` run writes the derived source, modification patch and exact
CMake command without invoking a compiler. Use a different output directory
for the subsequent full run.

The recipe builds `arm64-v8a`, API 29, shared C++ runtime, GLES and the same
16 KiB ELF LOAD/RELRO flags as the strict Android backend. It verifies required
C API exports and the modified revision in the binary, replaces only
`lib/arm64-v8a/libprojectM-4.so` with the supplied replacement tool, and signs
the aligned APK with a newly generated disposable RSA test key. The random key
password is passed through the child environment and is not logged or saved.
No existing key, including a production key, is read. A recipient wishing to
use a persistent key can instead align with `tools/replace_android_projectm.py`
and sign that output using Android's `apksigner` and their own key.

`proof-summary.json`, `commands.json`, `commands.log`, `elf-headers.txt`,
`signature-verification.txt` and `alignment-verification.txt` record the actual
build and packaging checks. `inputs-before.json` and `inputs-after.json` bind
the unchanged archive, patch, recipes, input APK and any existing baseline
libraries/source. Every non-signature APK payload entry must remain byte-for-
byte unchanged except the replaced library; the final signed APK must pass
both `apksigner verify` and `zipalign -c -P 16 -v 4`.

This script never calls `adb`, installs, uninstalls or reads application data.
The build and APK checks do not query the modified library on Android or prove
installation, decoded PCM, presets or GPU rendering. Runtime acceptance still
requires a spare device/emulator on which the user chooses to install their
signed APK, then verifies ordinary import/playback and visualisation. A new
signature cannot update an existing differently signed installation. Removing
that installation can erase app-private saved state; make any export/backup and
removal decision yourself. No removal command is part of this proof.

The historical 2026-10-24 strict-v4 trial rebuilt all 669 original-source inputs with NDK 27/API 29.
Its modified SO SHA-256 is
`be264470b6262078a7a60ba33bb9601029d1dd821e1aec7d16165d6c410f7172`;
the test-signed APK is
`439d37feef3347e31aeac6772e9c091b9cd8d70bc2bc91fbdbeb0b5fedb8a94f`.
All 99 other non-signature APK payload entries stayed byte-identical. ARM64 ELF
LOAD/RELRO alignment, APK alignment after signing and APK Signature Scheme v3
verification passed. Independent raw-ELF/hash checks confirmed those artifact
properties. The revision string was inspected in binary bytes; the Android API
and modified default were not queried at runtime. No device was accessed.

Run the offline source/notice provenance check and device-free safety guards:

```powershell
python -B tests/user-projectm-replacement/verify-vendored-provenance.py
python -B tests/user-projectm-replacement/test_android_proof.py
python -B tests/user-projectm-replacement/test_source_distribution.py
```

The provenance check verifies the full clean archive, exact remaining SOIL2 file
set and inherited notices. The old PowerVR implementation is excluded from new
distributions. `qualification.json` retains historical strict-v4 receipts and
records verified current no-PVR rebuild/replacement and ordinary Windows/Android
application PCM/render trials under schema2 `current_source`. Human acoustic
acceptance and unrun environment/reliability checks remain separate. See
[the provenance record](../../docs/projectm-vendored-sources.md).
