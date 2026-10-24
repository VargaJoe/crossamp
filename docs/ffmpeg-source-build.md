# Windows FFmpeg source build

New Windows builds use `7.1.1-crossamp-audio-1`, a separate audio CLI built from
upstream commit `db69d06eeeab4f46da15030a80d539efb4503ca8`. It has no FFmpeg source
patches or external codec/TLS libraries. It reports LGPL-2.1-or-later, with GPL,
version3 and nonfree code disabled. CrossAmp's Rust transport continues to verify
HTTPS, redirects, ICY and nested HLS requests before exposing loopback HTTP to
the decoder. Android remote playback remains unsupported.

The complete input lock is [source-lock.json](../tools/ffmpeg/source-lock.json).
The executable SHA-256 is
`be645874d64b404400c8b0a454889528fce540c1720e713e5333ad9f02d77d31`.
The assembled source ZIP SHA-256 is
`cc2b88b3bb7e73a4ae85f833b2e01972c268c2d42dae385d6530629a55c301e8`.
[qualified-build.json](../tools/ffmpeg/qualified-build.json) binds the binary,
source lock, build command, exact Linux/amd64 toolchain image and bounded tests.

The source ZIP contains the full FFmpeg tree, exact MinGW-w64 runtime and
compiler-rt sources, LLVM-MinGW build scripts, complete original notices,
configuration/build logs and a file-hash manifest. This includes MinGW's separate
notice for programs statically linked to its runtime. The compiler environment
is a prerequisite: Python 3.12+, Docker with Linux containers and the exact
digest-pinned LLVM-MinGW 20250305 image. The general-purpose compiler image itself
is not embedded in the source ZIP; its build scripts and component revisions are
supplied. After fetching that image, the FFmpeg build needs no network.

```powershell
docker pull mstorsjo/llvm-mingw@sha256:5008a0c83a770713a1dfdc3d9431a64b2264a7f3da670dfa25b0025b76787cc6
python tools/build_ffmpeg_source.py --output build/ffmpeg-source --build --package
.\tests\setup-remote-backend.ps1
```

Use a new output directory. The builder never installs a binary into `vendor/`;
the separate setup command validates the binary, receipt, source archives,
recipe and notices before installation. The Windows CMake install includes the
source ZIP, build/qualification receipts and full notices beside the app's legal
material. The source/notice companion includes the same verified ZIP.

Extract the source ZIP into a new short physical directory and run:

```powershell
python tools/build_ffmpeg_source.py --output build/rebuild --offline --build --package
```

Repeated source ZIPs can differ because build-log ordering and source evidence
differ. Setup accepts such a ZIP only after validating the same exact source
lock, archives, build command and qualified executable; it records the selected
ZIP's actual hash. The observed identical executable from the locked image is
an observed result, not a claim about arbitrary compilers or modified sources.

## Observed acceptance

The exact ZIP above was extracted into empty `build/fz4/` and rebuilt without
canonical sources, build cache or network. Its executable matched the pin.
The earlier independent extraction in `build/fr4/` also matched. The original
Gyan executable was used solely to generate own regression media; the candidate
decoded it through the real Rust transport. All 12 HTTP and 12 HTTPS tests passed,
covering WAV/MP3/FLAC/Vorbis/AAC/M4A, ICY, finite/live HLS, redirects, MIME fallback,
seek, TLS rejection, errors/timeouts/cancellation, queue transitions and actual
PCM/EQ/balance behavior. No FFmpeg video, general encoding or direct HTTPS CLI
support is promised by this audio-only build.

```powershell
python -B tests/test_ffmpeg_source.py
python -B tools/verify_ffmpeg_source.py --build-dir build/ffmpeg-source/build --source-package build/ffmpeg-source/ffmpeg-7.1.1-crossamp-audio-1-source.zip
# A separate full FFmpeg is needed only to encode the regression fixtures:
.\tests\run-remote-tests.ps1 -Ffmpeg vendor/ffmpeg/ffmpeg.exe -FixtureEncoder C:/path/to/full/ffmpeg.exe -Output build/remote-new
```

Ignored evidence: `build/ff4/remote-acceptance/`, `build/fc4/`, `build/fz4/`.
This closes the selected decoder's source/build-material gap. It does not qualify
the complete application, a new public release, or every enabled audio format.

## Historical Gyan RCs

Frozen RC+3 packages still contain the original Gyan 7.1.1 essentials executable,
SHA-256 `b90225987bdd042cca09a1efb5e34e9848f2d1dbf5fbcd388753a44145522997`.
Its exact static dependency/patch/build materials remain unavailable in the
reviewed [vendor mirror](https://github.com/GyanD/codexffmpeg/tree/7.1.1) and
[build description](https://www.gyan.dev/ffmpeg/builds/). The new source archive
does not cover that different executable. Those frozen packages remain unchanged
and blocked. New staging must use the new selected binary and new matching notices;
the packager rejects a raw Windows build containing the historical decoder.
