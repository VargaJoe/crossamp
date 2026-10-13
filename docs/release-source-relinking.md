# Corresponding source and library replacement

Distribution must offer the exact source and notices required by its components.
An upstream homepage, binary hash or successful playback test is not a complete
source/relinking proof. The release audit records evidence and open blockers;
publication is a separate maintainer decision.

## projectM source materials

The library is projectM 4.1.8, upstream commit
`4967dc003e5206d7df3ff447287f7609c47d2343`, with the versioned CrossAmp strict shader
patch. `tests/setup_visualization_backend.py` pins source archives and verifies the
original/derived file hashes before building. The patch and provenance JSON live
under `tests/patches/`.

The Windows recipe installs a source bundle under
`build/projectm-4.1.8/install/share/source/projectM/`, preserving its required layout,
archives, scripts, patch and notices. The Windows install step copies it to
`data/projectM-source/`. Include the complete current bundle and notices in the
release distribution or provide equivalent clearly linked source access. Build
from a fresh staging directory to avoid retaining older projectM materials.

Android uses the same modified projectM source with the GLES configuration in
`tests/setup_android_visualization_backend.py`. The NDK version, API, ABI, page
alignment and library hash are recorded in its build receipt. The ignored Android
install tree contains an archive and patch but is not itself a complete standalone
application rebuild/relink package. The APK does not embed the source archives.
Provide an exact companion source bundle containing the Android recipes and all
application material needed for the chosen replacement/relinking route.

In the extracted companion root, prepare the strict baseline in this order:

```powershell
.\tests\setup-visualization-backend.ps1
.\tests\setup-android-visualization-backend.ps1
```

The Android recipe imports the Windows source-verification module and requires
its prepared, derived source tree. Qualification helpers intentionally reject
edited sources. For a user modification, retain a separate prepared baseline,
copy its source/build configuration, apply the change there and invoke CMake with
the same documented NDK/API/GLES/16KiB options. Replace the resulting shared
library using `tools/replace_android_projectm.py`, then align/sign with the user's
own key. This baseline/order and supplied material do not establish the still-open
modified-library runtime acceptance gate.

## Replacement acceptance

For Windows, the application and helper load shared `projectM-4.dll` and
`glew32.dll`. A licence notice saying that these are replaceable is insufficient:
demonstrate that a user-modified, interface-compatible projectM build can replace
the distributed DLL and render actual decoded PCM. Preserve modification and
reverse-engineering rights needed to debug those changes.

For Android, projectM is a shared library inside the APK. A documented acceptance
procedure must cover rebuilding the modified library, replacing the correct ABI
entry, packaging with valid alignment, signing with a user-owned key, installing
the resulting application and rendering a preset. A user-signed application may
require removing the original application first because of Android signature
rules; warn that this can remove app-private saved state. Never supply a production
private signing key as a relinking artifact.

The runtime must support an interface-compatible modified library rather than
rejecting it solely for a changed VCS identity. Build qualification may retain
strict source/receipt pins; the user modification route must be explicit and
tested. Record the actual replacement identity in evidence.

### Historical isolated proof

An earlier local Windows isolated proof passed with a separately built modified
projectM DLL (37-second default instead of 30, revision suffix
`+user-default-duration-37-v1`). Its SHA256 is
`a3fc1862668b5cfa693eacf161c409f2757d8fa3eb3fb65a9c8ea67c6c30d93d`.
The unchanged helper consumed 91,584 actual FFmpeg-decoded WAV PCM frames, rendered
159 frames with 10 distinct framebuffer hashes, and exited cleanly. API probes
observed both defaults and the compatible 42-second setter/getter. Original
source/archive/patch/DLL hashes stayed unchanged. Repeatable recipes are included
under `tests/user-projectm-replacement/`; their README identifies required inputs.
These counts describe the recorded run, rather than fixed repeat-run thresholds.

That run is an isolated renderer/library test. It does not establish normal
Flutter app playback, Rust post-EQ audio, portable/installer replacement, Android
replacement, a fresh extracted-source rebuild or complete corresponding source.
Its hash and counts remain historical evidence, separate from the v3 trials below.

### Current v3 source and ordinary-app trials

The exact partial v3 source companion, SHA-256
`725bcd82bf4c3c9150869fd5bbc2277678aba2707862618afa9c049f30e3a132`,
was extracted into a fresh short physical directory with no prepared source, DLL
or build cache. Its supplied Windows baseline and separate modified DLL built
successfully; all 613 supplied inputs and the canonical cache remained unchanged.
The unchanged isolated renderer consumed 104,256 real FFmpeg-decoded PCM frames,
rendered 182 frames with 12 distinct framebuffer hashes and exited cleanly. The
modified default and compatible setter/getter returned 37 and 42 seconds. This
DLL's SHA-256 is
`ca3fb5da6fb0bcc2f50eb0ef40c93bb755815349ba0d825f165feae8eb389c3d`.
The receipts are `build/release-readiness/sc3/final-source-proof.json` and
`build/release-readiness/sc3/independent-verification.json`. Use a short physical
extraction/output directory: an earlier deeply nested extraction failed with
MSBuild FileTracker FTK1011 at 264–272-character tracking paths.

An ordinary v3 portable variant then replaced only `projectM-4.dll` with that
same DLL; the other 677 files remained unchanged. Normal audio selection and
Player → Visualisation delivered 179 additional rendered frames and 103,104
fresh native PCM frames while playing, with no PCM progress while paused or
stopped. Read-only status sampling and loaded-module hashes bound this evidence
to the replacement. The selected `101-per_frame` preset kept one framebuffer
hash, and the UI tool could not select/capture another preset. Visible changing
output, modified-EQ behavior and acoustic output remain unqualified. The receipt
is `build/release-readiness/win-modified-projectm-v3/trial-summary.json`.

These trials qualify the stated Windows rebuild/load/PCM slices. Installer
replacement, Android rebuild/replacement/install/rendering, complete FFmpeg and
static-dependency source, and public-release qualification remain open. See the
[validation ledger](release-validation.md) for the exact artifacts and boundaries.

LGPL3 section 4 permits either a suitable shared-library mechanism or provision of
the minimal corresponding library source and corresponding application code in a
form suitable for recombination/relinking. Installation information is required
when the applicable GPLv3 section 6 conditions require it. Publishing MIT
application source helps but does not prove that its toolchain, dependency and
installation route is complete. [LGPL3](https://www.gnu.org/licenses/lgpl-3.0.en.html),
[GPLv3](https://www.gnu.org/licenses/gpl-3.0.html).

## FFmpeg and MPL source

The Windows FFmpeg executable's exact complete corresponding-source route remains
a release blocker. Include the actual FFmpeg revision, external library revisions,
their source and required notices, patches and reproducible build instructions, or
verify an equivalent source-hosting route permitted by GPLv3. A source link for
FFmpeg alone does not resolve the statically linked dependencies.

The actual pinned Windows binary is **Gyan 7.1.1 essentials, static GPLv3**, SHA256
`b90225987bdd042cca09a1efb5e34e9848f2d1dbf5fbcd388753a44145522997`.
It reports GCC 14.2.0 (Rev1, MSYS2), `--enable-gpl --enable-version3
--enable-static`, and no `--enable-shared`. This distribution contains the
FFmpeg CLI executable; it is not an LGPL shared-library variant.

Optional local acquisition evidence lives under
`build/release-readiness/ffmpeg-source-evidence/`. Its manifest binds the full
`-version`, `-buildconf` and `-L` outputs and distribution README to that binary
hash. The vendor-indicated upstream FFmpeg commit is
`db69d06eeeab4f46da15030a80d539efb4503ca8`, also the official peeled `n7.1.1` tag.
The collected upstream archive has SHA256
`173ba614d8636491106cba08d79db469b5dee4b479388bc4fbcead8ca1fb79b1`.
When present and verified, the offline inventory copies these materials to
`source/materials/ffmpeg/`; packaging carries them into the partial companion.
The archive proves which upstream tree was acquired, not binary equivalence or
absence of vendor changes. [Vendor release](https://github.com/GyanD/codexffmpeg/releases/tag/7.1.1),
[upstream commit](https://github.com/FFmpeg/FFmpeg/commit/db69d06eeeab4f46da15030a80d539efb4503ca8).

The vendor README reports 34 external project versions, several only with short
Git-describe revision hints. Nine enabled libraries have no version in that list:
fontconfig, iconv, GnuTLS, libxml2, GMP, bzip2, xz/liblzma, zlib and OpenJPEG.
The inspected vendor mirror tag contains only its support README. Complete exact
external source archives, vendor patches, dependency/transitive build pins and
the toolchain recipe remain uncollected. A configure banner alone does not close
that gap. Obtain those materials for the exact existing build, or separately
authorize and qualify a source-pinned replacement; this collection changes no
binary or locked dependency. [Vendor mirror](https://github.com/GyanD/codexffmpeg/tree/7.1.1),
[vendor build description](https://www.gyan.dev/ffmpeg/builds/).

For MPL Symphonia crates, `tools/release_inventory.py` collects checksum-verified
cached `.crate` source archives when available. Include these archives, the MPL
source-availability notice and exact versions/checksums with the release source
materials. Missing archives are recorded explicitly; the generator downloads none.

The generated `source/materials/` directory has a flat evidence-oriented layout.
It is not advertised as directly executable. The maintainer must assemble and test
the final standalone source/relinking bundle and preserve access while required.
See [release licences](release-licenses.md).
