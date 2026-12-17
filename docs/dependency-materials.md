# Dependency-only source materials

The rc.2 and rc.3 application sources were private. The [application source export](release-licenses.md) for newer releases is separate. Public dependency source material
must not accidentally carry application source, original presets/art or the old
own MIT licence. `tools/package_dependency_materials.py` assembles a separate,
reviewable ZIP from the immutable qualified RC.2 source companion with SHA-256
`e8d4eede3e32cf4ba78d45b7b033bb1d1235f13c2ee56578a5d254da10ef92e7`.
It reads no application implementation from the current checkout and changes no
Windows package, installer or Android APK.

```powershell
python -B tools/package_dependency_materials.py
python -B -m unittest discover -s tests -p test_dependency_materials.py -v
```

The default output is
`build/release-readiness/private-source-audit/CrossAmp-0.1.0-rc.2-dependency-materials.zip`.
An existing output is preserved; use `--output` with a fresh path for a repeat run.
Packaging is offline, deterministic, and fails if its pinned input differs.

The package preserves exact projectM no-PVR and GLEW archives, the qualified FFmpeg
ZIP (including its four upstream/runtime archives), ten MPL Symphonia crates,
applicable individual third-party notices, library patches and the required
dependency recipes/parser regression sources. Recursive archive inspection checks
all nested paths, rejects traversal, duplicate entries, links and known product
paths, and records counts/hashes. This is a bounded technical check; it does not
claim a comprehensive legal certification or a semantic proof about every byte.

The allowlist excludes `android/app/src/**`, `windows/runner/**`, `native/**`,
`lib/**`, original CrossAmp logo/preset assets, the root own MIT licence, own
package notices, the generated Flutter aggregates containing that own MIT grant,
application SBOM/source inventories, and application runtime qualification
harnesses. Every omitted qualified input is listed in `DEPENDENCY_MATERIALS.json`.
The original companion remains immutable for private evidence and is not the new
public dependency kit.

The Windows dependency recipe remains byte-identical, including its parser-test
materials. The Android recipe is derived by removing only the JNI renderer build
directory and its configure/build/ELF-check calls, plus correcting its status
message. ProjectM's CMake options, NDK/API/ABI/page sizes and source hashes remain
unchanged. The generated manifest records original/output hashes. The library
patches and necessary build utilities are dependency modification/build material;
they are distinct from the excluded product renderers and private app source.

The embedded README contains independent preparation/build commands, compatible
Windows DLL replacement and Android APK library replacement, alignment and
user-owned-key re-signing instructions. The package supplies no private signing
keys. Baseline recipes remain strict; a user modifies a separate copy and reuses
the documented CMake configuration, rather than disabling integrity checks.

Verification covers exact selected source bytes, unchanged Android library build
configuration, no excluded outer/nested paths, repeatable assembly, non-overwrite,
changed-input rejection, and fresh extraction/preparation with sockets disabled
and without the private application files. Native compilation and actual user
replacement on Windows/Android are separate checks; source preparation alone is
not a new runtime acceptance claim. Preserve the existing qualified replacement
receipts when describing earlier results.

The 2026-10-26 local proof additionally extracted the new kit into
`build/release-readiness/private-source-audit/library-proof/` and ran its Android
entrypoint with the installed NDK 27.0.12077973. Both dependency CMake commands
(configure and install build) completed, all 666 strict/no-PVR source files and
the resulting ARM64/GLES library receipt/16KiB ELF alignment passed. No JNI wrapper
was built and none of the excluded application trees existed. The compact
`library-proof-summary.json` beside the ZIP records the library hash, build receipt,
commands and unchanged hashes of all five qualified input artifacts. This extends
the independent dependency-build proof; it is not a new install/device trial.
