# Third-party corresponding-source archive

This directory contains a historical third-party source archive. The current
website links the matching GitHub Releases dependency archive and keeps
the application export under CrossAmp Code License 1.0 separate. Never substitute
the earlier archive for a newer release.

The legal-page archive contains the required projectM/FFmpeg/Symphonia library
sources, library modifications/build recipes and individual third-party notices.
It excludes the CrossAmp UI, Rust player/skin engines and Android/Windows product
renderers, as checked by tools/package_dependency_materials.py and its tests.
For GitHub releases the builder checks the dependency metadata and generates the versioned
GitHub URL. Check the downloaded archive against `website/dependency-materials.json`
before switching the live site. This directory stays outside current site output.
See [the dependency materials guide](../../docs/dependency-materials.md).
