# Third-party corresponding-source archive

This is a versioned third-party source input for the static website build, not a
CrossAmp application build or an export of its private repository. Keeping this
reviewed input with the website lets the existing Netlify main build work without
machine-local files, new credentials or a replacement MEGA upload.

The legal-page archive contains the required projectM/FFmpeg/Symphonia library
sources, library modifications/build recipes and individual third-party notices.
It excludes the CrossAmp UI, Rust player/skin engines and Android/Windows product
renderers, as checked by tools/package_dependency_materials.py and its tests.
The static builder verifies its exact filename/size/SHA-256 against
website/dependency-materials.json before copying this single archive. This README
is not copied into the public website. Root application licences and native beta
binaries are unchanged. See docs/dependency-materials.md for provenance and proof.
