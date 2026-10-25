# Licence and source index

CrossAmp's original source is covered by the repository [MIT licence](../LICENSE).
Third-party libraries, fonts, presets and other assets retain their own licences.

The checked-in visualization notices and licence texts are under
[`assets/visualizations/licenses/`](../assets/visualizations/licenses/), indexed by
[`assets/visualizations/NOTICE.md`](../assets/visualizations/NOTICE.md). The source
manifest pins upstream notice/preset hashes. It is not a complete application SBOM.

Original branding and the approved website render are documented in the
[brand rights registry](../assets/branding/rights-registry.md) and
[website media provenance](../website/media/README.md), with their MIT attribution
preserved. These records do not grant rights to imported community content.

Generate the dependency and artifact inventory from the repository root:

```powershell
python tools/release_inventory.py --output build/release-readiness/audit
```

The ignored output provides SPDX metadata, full copied licence texts, source
materials and explicit unresolved obligations. Include the current generated
notices and verified corresponding-source materials in the final distribution;
do not replace the full texts with this index. Generated evidence does not certify
licence compliance or authorize a release.

See [release licences](../docs/release-licenses.md),
[source and relinking](../docs/release-source-relinking.md) and
[privacy](../docs/privacy.md). New Windows builds carry the separately verified
[FFmpeg source/build ZIP](../docs/ffmpeg-source-build.md); it does not cover the
different Gyan executable in historical frozen RCs. The remaining PowerVR and
projectM device/runtime gates require resolution before
publication. Fresh-source rebuilds, changing ordinary-app framebuffer/PCM and
Android rebuild/replacement/signing slices are recorded in the
[validation ledger](../docs/release-validation.md). Device rendering, full visual
capture and human acoustic acceptance remain separate.

For newly staged Windows packages, [CRT evidence](../docs/windows-crt-redistribution.md)
records the confirmed individual-project context, official full runtime terms,
and checks for unmodified x64 release DLLs from the build compiler installation.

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
