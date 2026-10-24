# projectM vendored image-code provenance

This record covers the SOIL2 image code inside the exact projectM 4.1.8 release
archive, SHA-256
`f72135e8b8e5fd807f908537255b41ac7ba4830309265e830cb756535487239e`.
The archive identifies upstream commit
`4967dc003e5206d7df3ff447287f7609c47d2343`. CrossAmp's strict-shaders-v4 patch
changes no `vendor/SOIL2/` file. The complete original vendored source is retained
inside that archive; the adjacent provenance JSON records each file hash.

`vendor/SOIL2/CMakeLists.txt` builds SOIL2 as an object library. Its C objects
and the stb/PVR/PKM implementations included by `SOIL2.c` enter the projectM
shared library on both Windows and Android. Their obligations must therefore
be considered together with projectM, even though SOIL2 is not a separate DLL.

| Exact source | Declaration/evidence | Preserved distribution material |
| --- | --- | --- |
| `SOIL2.c`, `image_DXT.c/.h` | Original headers declare public domain; Jonathan Dummer and SOIL2 fork attribution remain. | Original archive and `SOIL2-NOTICE.txt`. |
| `stb_image.h`, `stb_image_write.h` | Bundled versions 2.05 and 0.98 declare public domain. `stb_image.h` also contains a fallback permission to copy/modify where that dedication is not recognised. This record does not substitute the current stb dual licence for these exact old files. | Original archive and exact original declarations in `SOIL2-NOTICE.txt`. |
| `image_helper.c/.h` | Original headers designate the MIT licence and Jonathan Dummer. | Original archive and `SOIL2-image-helper-MIT.txt`, including attribution and complete MIT terms. |
| `etc1_utils.c/.h` | Both exact headers are Copyright 2009 Google Inc., Apache License 2.0. | Original archive, `Apache-2.0.txt` and Google attribution in `SOIL2-NOTICE.txt`. |
| `stbi_pvr_c.h`, `pvr_helper.h` | Decompressor names Imagination Technologies Limited and `PVRTDecompress.cpp`; the helper says it is taken from the PowerVR SDK. Neither exact file supplies a permission grant. | Original archive, original attribution, modern SDK MIT text, and the separately preserved historical SDK MIT text. Exact older-code permission remains unresolved below. |

The primary projectM files for
[ETC1 source](https://github.com/projectM-visualizer/projectm/blob/4967dc003e5206d7df3ff447287f7609c47d2343/vendor/SOIL2/etc1_utils.c),
[ETC1 header](https://github.com/projectM-visualizer/projectm/blob/4967dc003e5206d7df3ff447287f7609c47d2343/vendor/SOIL2/etc1_utils.h),
[image helper](https://github.com/projectM-visualizer/projectm/blob/4967dc003e5206d7df3ff447287f7609c47d2343/vendor/SOIL2/image_helper.c),
[PVR decoder](https://github.com/projectM-visualizer/projectm/blob/4967dc003e5206d7df3ff447287f7609c47d2343/vendor/SOIL2/stbi_pvr_c.h)
and [PVR helper](https://github.com/projectM-visualizer/projectm/blob/4967dc003e5206d7df3ff447287f7609c47d2343/vendor/SOIL2/pvr_helper.h)
were fetched and byte-compared with this release archive. All five match.

Apache-2.0 section 4 requires the licence copy, retention of applicable original
source notices and notices of modified files; its NOTICE obligation applies if
the work includes such a file. The exact release archive contains no SOIL2
NOTICE file beyond source declarations. CrossAmp's strict patch changes no ETC1
file. Keep the supplied original headers/attribution and licence with any
distributed source, and mark any later ETC1 changes prominently.
[Apache licence](https://www.apache.org/licenses/LICENSE-2.0).

CrossAmp's projectM notice selects the permitted LGPL3 option for the library
containing Apache-2.0 ETC1 code. Preserve the original projectM COPYING and
LGPL-2.1 text alongside LGPL3/GPL3 notices rather than replacing inherited
notices. See [release source/relinking](release-source-relinking.md) and
[visualisation notices](../assets/visualizations/NOTICE.md).

## Exact PowerVR boundary

An official historical PowerVR SDK release, `R14.2-v3.4`, commit
`8350f668a443f88c22107c4b81d79675e3d6b536`, includes
[MIT terms](https://github.com/powervr-graphics/Native_SDK/blob/8350f668a443f88c22107c4b81d79675e3d6b536/LICENSE_POWERVR_SDK.txt),
[PVRTDecompress.cpp](https://github.com/powervr-graphics/Native_SDK/blob/8350f668a443f88c22107c4b81d79675e3d6b536/Tools/PVRTDecompress.cpp)
and [PVRTTexture.h](https://github.com/powervr-graphics/Native_SDK/blob/8350f668a443f88c22107c4b81d79675e3d6b536/Tools/PVRTTexture.h).
The complete historical licence is preserved as `PowerVR-SDK-R14.2-MIT.txt`.
It requires its copyright and permission notice to accompany copies or
substantial portions of that software.

This historical SDK contains legacy PVR texture declarations, but its decoder
is a different implementation: it lacks the vendored `Unpack5554Colour`,
`InterpolateColours` and `AMTC_BLOCK_STRUCT` implementation. Its MIT licence,
the modern SDK's MIT licence, and SOIL2's modern MIT-0 headline do not establish
the exact licence chain of that older copied decoder. No claim of byte identity
or complete permission provenance is made. This remains an explicit release
blocker until the originating terms are established or the code is replaced
or excluded and the new library/package is qualified.

## Bounded remediation candidate

The existing `STBI_NO_PVR` macro gates the copied decoder include in
`stb_image.h` and its stb detection/load paths, including the extension probe.
Adding that compile definition privately to the SOIL2 target can omit the old
software decoder. It does **not** remove every PowerVR-derived declaration:
`SOIL2.c` still includes `pvr_helper.h` and compiles direct PVR upload functions.
There is no corresponding complete SOIL2 CMake option in this pinned tree.

A complete exclusion would also guard or remove that header, related constants,
direct upload functions and callers, while keeping a clear unsupported-format
result. That changes the qualified library/source patch and requires a new
source identity, hashes, Windows regression/replacement tests and Android build
and device tests. No such change is included in the strict-shaders-v4 baseline
or the current user-modified-library proof.
