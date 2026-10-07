# projectM strict shader errors, version 1

The source release is projectM 4.1.7, commit
`e0b0a967f0ffd7d332106c366668ed271718472b`:
https://github.com/projectM-visualizer/projectm/releases/tag/v4.1.7

Crossamp's modification is the exact, checksum-pinned unified diff
`projectm-4.1.7-strict-shader-errors.patch`. Its canonical LF SHA-256 is
`eb99fdd08ee0c7c2c5e5070b69ab0bda4ba8c20d2b0af78e33e24dfaa5efd385`.
The accompanying JSON records both changed files' original and derived SHA-256.
The local modification was made for Crossamp on 2026-10-04 and retains
projectM's LGPL-2.1-or-later terms.

Only four existing silent `Renderer::ShaderException` catch bodies are changed:
the composite and warp shader source-loading and compilation catches. Each now
throws `std::runtime_error` with its stage name and the original `ex.message()`;
the two files explicitly include `<stdexcept>`. A bare rethrow would lose the
diagnostic because upstream `ShaderException` has no `what()` override.
The existing outer `ProjectM::LoadPresetFile` / `LoadPresetData` catches and C API
preset-failure callbacks are unchanged. The current preset remains selected
when loading the replacement fails.

No equation parsing, shader translation, supported version selection, rendering,
texture behavior, or ABI is changed. In particular, shader text without active
`PSVERSION` / `PSVERSION_WARP` / `PSVERSION_COMP` metadata can still be ignored by
upstream; this patch only propagates failures from shaders the renderer attempts
to load. The original `260-compshader-noise_lq.milk` regression file lacks this
metadata and is not shader-qualified by merely loading its unchanged bytes.

The recipe verifies the two original release archives and source caches first.
It derives a separate `build/projectm-4.1.7/libprojectM-4.1.7-crossamp-strict-shaders-v1`
directory, applies the exact patch with context and output checksums, and verifies
all cached derived files before modifying any of them. Unexpected additions or
local modifications stop the build and remain available for inspection. The
original archive and extracted source are never patched or deleted.

The C API version stays 4.1.7. Runtime VCS metadata is
`e0b0a967f0ffd7d332106c366668ed271718472b+crossamp-strict-shaders-v1`, so the
modified library is clearly distinguishable from the upstream release.

Run `tests/setup-visualization-backend.ps1`; use `-CheckOnly` to verify an
already-built installation. The build log is
`build/projectm-4.1.7/setup.log`. The actual invalid-warp and invalid-composite
callback checks need the separate WGL integration test; DLL loading alone does
not demonstrate error propagation or rendered output.

## Corresponding source for distribution

The recipe installs a self-contained source bundle under
`build/projectm-4.1.7/install/share/source/projectM/`. Include that entire bundle
with the DLL distribution, through the same download location. It preserves the
repo layout for the two verified archives, setup scripts, exact patch and
provenance JSON, and all dependency notices. From that bundle's root, running
`tests/setup-visualization-backend.ps1` rebuilds the dependency without needing
the full Crossamp repository. Keep the sibling `share/licenses/projectM/`
notices with the binaries as well.
