# projectM visualization notices

The five bundled `.milk` files are small upstream **regression presets**, intended
to exercise equations, PCM waves, a composite shader and frequency bands. They
are not a curated community visual art pack. Their original bytes and filenames
are preserved. External community presets remain separate user imports.

Each preset is attributed to the projectM Team under the repository's
[COPYING](licenses/projectM-COPYING.txt), which grants **LGPL-2.1-or-later**.
No file-specific license exception appears in these selected files. The full
[LGPL 2.1 text](licenses/projectM-LGPL-2.1.txt) accompanies them.

| File | Exercise | Attribution and exact upstream source |
| --- | --- | --- |
| `101-per_frame.milk` | Per-frame border color | projectM Team, LGPL-2.1-or-later — [source](https://github.com/projectM-visualizer/projectm/blob/e0b0a967f0ffd7d332106c366668ed271718472b/presets/tests/101-per_frame.milk) |
| `110-per_pixel.milk` | Per-pixel zoom and per-frame color | projectM Team, LGPL-2.1-or-later — [source](https://github.com/projectM-visualizer/projectm/blob/e0b0a967f0ffd7d332106c366668ed271718472b/presets/tests/110-per_pixel.milk) |
| `250-wavecode.milk` | Custom PCM waveform | projectM Team, LGPL-2.1-or-later — [source](https://github.com/projectM-visualizer/projectm/blob/e0b0a967f0ffd7d332106c366668ed271718472b/presets/tests/250-wavecode.milk) |
| `260-compshader-noise_lq.milk` | Upstream composite shader candidate; not shader-qualified | projectM Team, LGPL-2.1-or-later — [source](https://github.com/projectM-visualizer/projectm/blob/e0b0a967f0ffd7d332106c366668ed271718472b/presets/tests/260-compshader-noise_lq.milk) |
| `300-beatdetect-bassmidtreb.milk` | Bass, mid and treble analysis | projectM Team, LGPL-2.1-or-later — [source](https://github.com/projectM-visualizer/projectm/blob/e0b0a967f0ffd7d332106c366668ed271718472b/presets/tests/300-beatdetect-bassmidtreb.milk) |

The unchanged bundled preset files are pinned to [projectM 4.1.7](https://github.com/projectM-visualizer/projectm/releases/tag/v4.1.7),
commit `e0b0a967f0ffd7d332106c366668ed271718472b`. The native Windows runtime uses
[projectM 4.1.8](https://github.com/projectM-visualizer/projectm/releases/tag/v4.1.8),
commit `4967dc003e5206d7df3ff447287f7609c47d2343`. The helper and libprojectM share GLEW 2.2.0 through `glew32.dll`. The helper must initialize
GLEW after making its WGL context current and before creating projectM.

The unchanged `260-compshader-noise_lq.milk` contains composite shader text but
has no `PSVERSION` / `PSVERSION_COMP` metadata. Upstream therefore ignores that
shader by default. It remains an exact upstream test candidate and is explicitly
**not shader-qualified**; loading it is not evidence of shader or generated
texture execution. Shader integration tests must activate the metadata in their
own derived test input without rewriting this original asset.

Crossamp applies the strict shader error patch documented in
[the strict shader patch](../../tests/patches/README.md) to a separate derived projectM source tree. It turns four silent composite/warp
shader fallbacks into stage-specific exceptions handled by the existing preset
failure callback. The C API version and preset assets remain unchanged. Unused PVR support is
excluded in a separate deterministic source derivation; the distributed source
archive contains that cleaned source rather than the original PVR code. The extended patch retains the first HLSL parser cause and transpiled
source line before the full shader source. It also keeps random-image choices
shared across shader stages while resolving each sampler alias and texture prefix
with its own wrap/filter settings. The runtime VCS identifier carries
`+crossamp-strict-shaders-v4-no-pvr-v1`. The generator remaps HLSL user identifiers
`noise1` through `noise4` to avoid GLSL built-in collisions, and explicitly
converts Boolean `saturate` inputs to the selected float overload, preserving
both comparison expressions and explicit Boolean casts.

## Library dependency notices

- projectM Team: LGPL-2.1-or-later; original full [COPYING](licenses/projectM-COPYING.txt)
  and [LGPL 2.1](licenses/projectM-LGPL-2.1.txt). When distributing the combined
  library with the Apache-2.0 ETC1 implementation below, exercise the permitted
  LGPL 3 later-version option; the full [LGPL 3](licenses/LGPL-3.0.txt) and its
  referenced [GPL 3](licenses/GPL-3.0.txt) are supplied. See the FSF's
  [license compatibility guidance](https://www.gnu.org/licenses/quick-guide-gplv3.html).
- HLSL parser, Unknown Worlds Entertainment, Inc. (2013–2014):
  [MIT notice](licenses/hlslparser-MIT.txt), from
  [the pinned vendor source](https://github.com/projectM-visualizer/projectm/blob/e0b0a967f0ffd7d332106c366668ed271718472b/vendor/hlslparser/LICENSE).
- projectm-eval 1.0.7, projectM Team (2023): [MIT notice](licenses/projectm-eval-MIT.txt),
  included in the projectM source release.
- GLM 0.9.9.0, G-Truc Creation (2005–2017): the MIT alternative from its
  [official versioned manual](https://github.com/g-truc/glm/blob/fe7c7b5ac15ba8d5c9c45984831dc2e830726b33/manual.md#licenses),
  preserved in [GLM notice](licenses/GLM-0.9.9.0-MIT.txt).
- GLEW 2.2.0, Milan Ikits, Marcelo Magallon, Lev Povalahev, Brian Paul and
  Khronos Group: [full GLEW license](licenses/GLEW-LICENSE.txt), covering its
  BSD-style and MIT notices; [official source release](https://github.com/nigels-com/glew/releases/tag/glew-2.2.0).
- SOIL2, Martin Lucas Golini / Jonathan Dummer, and stb, Sean Barrett:
  public-domain source declarations; SOIL2's image helper is MIT and its
  ETC1 implementation is Apache-2.0, Copyright 2009 Google Inc.
  Preserve [the exact vendored notices](licenses/SOIL2-NOTICE.txt),
  [image-helper MIT terms](licenses/SOIL2-image-helper-MIT.txt), and
  [the complete Apache 2.0 text](licenses/Apache-2.0.txt).
- CrossAmp excludes the unused PVR/PVRTC image decoder, PVR format probes and
  direct-upload support from SOIL2. PNG/JPEG, the embedded TGA images and the
  retained non-PVR loaders stay available. The exact cleaned source and its
  reproducible derivation are recorded in the
  [vendored provenance](licenses/PROJECTM_VENDORED_PROVENANCE.json) and
  [removal manifest](../../tests/patches/projectm-4.1.8-no-pvr.json).

`licenses/SOURCE_MANIFEST.json` records source URLs and SHA-256 hashes for the
copied notices and presets. No license for a curated community pack is inferred
from the licenses of these regression samples or of the renderer.

## Binary distribution and corresponding source

Keep `projectM-4.dll` and `glew32.dll` replaceable, provide prominent library and
license notices, and permit modification and reverse engineering for debugging
those modifications. Supply the complete corresponding library source and build
materials, including modifications, through the same distribution location as
the DLLs. The checksum-verified `libprojectM-4.1.8-crossamp-no-pvr-v1.tar.gz`, `glew-2.2.0.tgz`, and
the repository's `tests/setup_visualization_backend.py`, `tests/projectm_no_pvr.py`, its pinned manifest, and the exact
`tests/patches/projectm-4.1.8-strict-shader-errors.patch` provide the dependency
sources, Crossamp modification and build recipe. The setup installs a complete
rebuildable bundle in `install/share/source/projectM/`; include it and all
component notices with the binary distribution.
Windows packages also require the supported Microsoft Visual C++ runtime.

## CrossAmp original presets

`CrossAmp - audio chroma.milk`, `CrossAmp - stereo aurora.milk`, `CrossAmp - texture lattice.milk` and `textures/crossamp_grid.png` are original CrossAmp contributions, copyright (c) 2026 VargaJoe, under the [CrossAmp Artwork, Skins and Visualizations License 1.0](../../licenses/CrossAmp-artwork.txt). The chroma preset has no time expression and proves actual audio-dependent final-framebuffer output. The texture is an original deterministic 32-pixel grid.
