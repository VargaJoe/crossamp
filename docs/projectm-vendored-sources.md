# projectM vendored image-code provenance

The current projectM source is the deterministic CrossAmp no-PVR derivation of
projectM 4.1.8, upstream commit `4967dc003e5206d7df3ff447287f7609c47d2343`.
The owner authorized removal of unused PVR support on 2026-10-25 while preserving
current CrossAmp functions. The revision is
`4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v4-no-pvr-v1`.
This source identity requires fresh binary and runtime qualification; earlier
strict-v4 receipts apply only to their historical artifacts.

## Distributed source

Only `libprojectM-4.1.8-crossamp-no-pvr-v1.tar.gz` is distributed. Its SHA-256 is
`1d58c6891f60e7e8d62b0c589feddefbf24775d59b6a832257ea0896aafd74fc`.
It contains 666 files and precedes the independent strict-shader patch.
`tests/projectm_no_pvr.py` and
`tests/patches/projectm-4.1.8-no-pvr.json` record the deterministic sanitizer,
original download URL/hash, affected file hashes and removed source line ranges.
They do not contain the removed implementation or a deletion patch that could
recreate it. The original archive and old PVR files must not enter a new package.

The sanitizer removes `stbi_pvr.h`, `stbi_pvr_c.h` and `pvr_helper.h`, together
with PVR detection, decoding, direct-upload declarations/implementation, capability
probes, flags and build references. Other SOIL2 image code remains. CrossAmp
continues to use its PNG/JPEG texture import and built-in RLE TGA images. This is
an explicit removal of unused native PVR support, not a pixel-changing decoder
replacement. Existing historical builds are preserved outside new distributions.

The full clean archive hash, complete SOIL2 file set/hash and preserved notices
are checked by `tests/user-projectm-replacement/verify-vendored-provenance.py`.
`PROJECTM_VENDORED_PROVENANCE.json` binds those exact materials. Packaging checks
reject the original archive and removed source filenames. The strict-shader
patch changes no `vendor/SOIL2/` file.

## Retained code and notices

`vendor/SOIL2/CMakeLists.txt` builds SOIL2 as an object library entering projectM
on Windows and Android. Its retained obligations accompany the shared library.

| Retained source | Exact declaration/evidence | Preserved material |
| --- | --- | --- |
| `SOIL2.c`, `image_DXT.c/.h` | Original headers declare public domain; original attribution is retained. SOIL2 modifications are marked. | Clean source and `SOIL2-NOTICE.txt`. |
| `stb_image.h`, `stb_image_write.h` | Bundled versions 2.05 and 0.98 declare public domain; the original fallback permission in `stb_image.h` is retained. The current stb dual licence is not substituted. | Clean source and `SOIL2-NOTICE.txt`. |
| `image_helper.c/.h` | MIT, Jonathan Dummer. | Clean source and complete `SOIL2-image-helper-MIT.txt`. |
| `etc1_utils.c/.h` | Copyright 2009 Google Inc., Apache-2.0. | Clean source, `Apache-2.0.txt` and Google attribution in `SOIL2-NOTICE.txt`. |

The exact original image-helper and ETC1 files were byte-compared with the
[upstream projectM tree](https://github.com/projectM-visualizer/projectm/tree/4967dc003e5206d7df3ff447287f7609c47d2343/vendor/SOIL2).
They remain unchanged. projectM's LGPL-2.1-or-later declaration and complete
LGPL2.1/LGPL3/GPL3 texts are preserved; CrossAmp selects LGPL3 for this library
containing Apache-2.0 ETC1 code. See [source and relinking](release-source-relinking.md).

## Historical PVR investigation

The removed old decoder named Imagination Technologies and `PVRTDecompress.cpp`
but supplied no complete permission grant for those exact bytes. Later SDK MIT
texts and the original importer's recollection did not establish its exact
permission chain. The credited core matched SOIL2's
[2013 introduction](https://github.com/SpartanJ/SOIL2/commit/5788f9418f82e091e12b32c18170b11e33607b2c),
while an isolated R14.2 MIT replacement changed decoded output and was not
integrated. Original URLs/hashes and historical licence texts remain provenance
metadata; they do not authorize redistribution of the removed implementation.

The specific permission uncertainty is excluded from new source distributions by
the verified no-PVR derivation. This does not qualify a new DLL/APK automatically.
Fresh build, current-function regression, modified-library replacement and final
runtime/package acceptance remain separate evidence gates. See the
[validation ledger](release-validation.md).
