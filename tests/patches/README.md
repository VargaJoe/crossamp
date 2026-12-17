# projectM strict shader errors, version 4

The source release is projectM 4.1.8, commit
`4967dc003e5206d7df3ff447287f7609c47d2343`:
https://github.com/projectM-visualizer/projectm/releases/tag/v4.1.8

Crossamp's modification is the exact, checksum-pinned unified diff
`projectm-4.1.8-strict-shader-errors.patch`. Its canonical LF SHA-256 is
`81547abd073f59bffe276a9aea7708c0dab9a023f48ba5c931b3098f6ed3b540`.
The accompanying JSON records all changed files' original and derived SHA-256.
The local modification was made for Crossamp on 2026-10-04 and extended on 2026-10-09 and retains
projectM's LGPL-2.1-or-later terms.

Four existing silent `Renderer::ShaderException` catch bodies are changed:
the composite and warp shader source-loading and compilation catches. Each now
throws `std::runtime_error` with its stage name and the original `ex.message()`;
the two files explicitly include `<stdexcept>`. A bare rethrow would lose the
diagnostic because upstream `ShaderException` has no `what()` override.
The HLSL tokenizer also retains its first error and token line. The parser exposes
that diagnostic; shader parse exceptions place it before the unchanged full source.
The line is explicitly labelled as a transpiled-source line, not an original
`warp_N`/`comp_N` line. No invalid shader is accepted and no shader text is removed.
Run `tests/run-visualization-parser-tests.ps1` for first-error retention, line,
rejection, and reset checks, plus a native WGL regression that renders a generated
PNG through qualified/plain random sampler aliases across warp and composite.
Missing pools and unmatched qualified prefixes must still fail. The separate
application smoke remains necessary for playback and UI integration.

The existing outer `ProjectM::LoadPresetFile` / `LoadPresetData` catches and C API
preset-failure callbacks are unchanged. The current preset remains selected
when loading the replacement fails.

Random slot caching now shares the selected image across stages while rebuilding
each sampler descriptor with its current name, unqualified texsize name, and
qualified wrap/filter settings. Pool selection uses the unqualified random name
so `fc_rand00_prefix` filters the `prefix` pool correctly. This fixes valid shader
aliases without supplying fallback textures or accepting invalid shaders.

The GLSL generator also remaps HLSL user identifiers `noise1` through `noise4`
so their signatures cannot collide with GLSL built-ins. Boolean `saturate` inputs
are explicitly converted through the parser-selected float overload before
clamping; scalar and vector inputs preserve HLSL zero/one semantics. The native
WGL regressions compile and render both cases, alongside the cache-alias checks.
Explicit scalar/vector Boolean casts retain the outer numeric constructor;
a constant framebuffer regression checks true/false as numeric one/zero.

No equation parsing, supported version selection, or public C ABI is changed.
In particular, shader text without active
`PSVERSION` / `PSVERSION_WARP` / `PSVERSION_COMP` metadata can still be ignored by
upstream; this patch only propagates failures from shaders the renderer attempts
to load. The original `260-compshader-noise_lq.milk` regression file lacks this
metadata and is not shader-qualified by merely loading its unchanged bytes.

The recipe verifies the two original release archives and source caches first.
It derives a separate `build/projectm-4.1.8/libprojectM-4.1.8-crossamp-strict-shaders-v4-final`
directory, applies the exact patch with context and output checksums, and verifies
all cached derived files before modifying any of them. Unexpected additions or
local modifications stop the build and remain available for inspection. The
original archive and extracted source are never patched or deleted.

The C API version stays 4.1.8. Runtime VCS metadata is
`4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v4`, so the
modified library is clearly distinguishable from the upstream release.

Run `tests/setup-visualization-backend.ps1`; use `-CheckOnly` to verify an
already-built installation. The build log is
`build/projectm-4.1.8/setup.log`. The actual invalid-warp and invalid-composite
callback checks need the separate WGL integration test; DLL loading alone does
not demonstrate error propagation or rendered output.

## Corresponding source for distribution

The recipe installs a self-contained source bundle under
`build/projectm-4.1.8/install/share/source/projectM/`. Include that entire bundle
with the DLL distribution, through the same download location. It preserves the
repo layout for the two verified archives, setup scripts, exact patch and
provenance JSON, and all dependency notices. From that bundle's root, running
`tests/setup-visualization-backend.ps1` rebuilds the dependency without needing
the full Crossamp repository. Keep the sibling `share/licenses/projectM/`
notices with the binaries as well.

## Approved PVR-free source derivation

Before applying this unchanged strict-shader patch, current builds use the
deterministic clean no-PVR source archive described by
`projectm-4.1.8-no-pvr.json` and `../projectm_no_pvr.py`. The original archive
is a private derivation input; new distributions include only the cleaned source
archive. The current VCS suffix is `+crossamp-strict-shaders-v4-no-pvr-v1`.
All retained formats, embedded TGA images and random/named sampler behavior
are independently checked; PVR decoding/probing/direct uploads are removed.
