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

## Preservation requirement and new provenance evidence

The owner requires all current functions to remain available and prior consultation
before a feature-affecting change. No PVR decoder, helper, format probe or direct
upload API has been removed or disabled. A historical exclusion proposal is not
approved. SOIL2 remains in use for PNG/JPEG textures and the built-in RLE TGA
images; a PVR header probe is reachable before TGA fallback. The normal CrossAmp
import validates PNG/JPEG, but that does not prove every native PVR path unused.

On 2026-10-25, the complete credited decoder core was compared with SOIL2's
[2013 introduction commit](https://github.com/SpartanJ/SOIL2/commit/5788f9418f82e091e12b32c18170b11e33607b2c).
All16,793bytes are identical (SHA-256
`69d6904ecddfb593d0fc69c60968162f5d550f025cd8389dae2a3d6ef64d5e61`).
The helper differs only in removal of its struct tag. The
[original importer recalls an MIT SDK](https://github.com/projectM-visualizer/projectm/issues/1046#issuecomment-6179609519),
but cannot identify its version or original notice. This is useful provenance
information, rather than a new grant from Imagination.

A complete [pre-import official SDK EULA capture](https://web.archive.org/web/20121214191407id_/http://www.imgtec.com/powervr/insider/sdkdownloads/sdk_licence_agreement.asp)
allows component redistribution with conditions, including an explicit
restriction on combinations that impose open-source obligations on SDK code.
That document cannot simply be labelled MIT or treated as proven permission for
the LGPL projectM combination. Official later forum statements allow source
[translation/derivatives](https://forums.imgtec.com/t/sdk-licensing-question-about-code-translation/2317/2)
and [binary redistribution](https://forums.imgtec.com/t/sdk-license-questions/2299/7),
but do not independently establish an unrestricted grant for this exact old core.
The precise older-code permission remains unresolved.

An isolated experiment with the official R14.2 MIT decoder exercised24,576
synthetic2bpp/4bpp inputs across power-of-two dimensions.24,394decoded images
differed from the old algorithm (including differences as large as160in one
8-bit channel). Random compressed blocks are a diagnostic comparison, not a
measure of visible differences in the owner's actual images. This rules out
claiming a pixel-identical decoder swap. No replacement is integrated; any
proposal must retain raw PVR/PVRTC2/PVRTC4 loading, all other image formats,
probing and direct-upload APIs, and must explain this output change before
consulting the owner. Existing qualified library/source identities remain unchanged.
