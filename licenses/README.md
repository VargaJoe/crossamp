# Licence and source index

CrossAmp application code in this tree is covered by the [CrossAmp Code License 1.0](../LICENSE).
See [NOTICE.md](../NOTICE.md) for attribution and scope.
Third-party libraries, fonts, presets and other assets retain their own licences.

The checked-in visualization notices and licence texts are under
[`assets/visualizations/licenses/`](../assets/visualizations/licenses/), indexed by
[`assets/visualizations/NOTICE.md`](../assets/visualizations/NOTICE.md). The source
manifest pins upstream notice/preset hashes. It is not a complete application SBOM.

The original CrossAmp artwork and presets use the
[CrossAmp Artwork, Skins and Visualizations License 1.0](CrossAmp-artwork.txt).
For the full development repository's artwork provenance records, see
`assets/branding/rights-registry.md` and `website/media/README.md`.
These records do not grant rights to imported community content.

Generate the dependency and artifact inventory from the repository root:

```powershell
python tools/release_inventory.py --output build/release-readiness/audit
```

The ignored output provides SPDX metadata, full copied licence texts, source
materials and explicit unresolved obligations. Include the current generated
notices and verified corresponding-source materials in the final distribution;
do not replace the full texts with this index. Generated evidence does not certify
licence compliance or authorize a release.

The application source archive and third-party source materials are separate.
Preserve the library modification, replacement and relinking materials with
the relevant build. Windows FFmpeg builds use the qualified source recipe in
`tools/ffmpeg/`. The Windows CRT terms are recorded in
[Microsoft's runtime terms](Microsoft-Visual-Cpp-Runtime-2015-2022.txt)
and [the provenance record](windows-crt-provenance.json).
The development repository has separate release, privacy and validation
guides under `docs/`. They refer to specific historical builds.

## Exact upstream evidence

`evidence/MANIFEST.json` binds the small licence fallback collection to each
published crate's Cargo.lock checksum and `.cargo_vcs_info.json` revision. The
upstream package manifest and root MIT/Apache texts were retrieved at that exact
commit. The offline generator verifies the archive, revision, version, licence
declaration and file hashes before using them. These files fill omissions in
published workspace subcrate archives; they do not replace source obligations.

Official cached Flutter aggregates and the NDK's exact libc++ section are retained
as opaque SPDX `LicenseRef` records with complete extracted text, because reducing
an aggregate to a guessed single licence would lose declarations and exceptions.
