# Release licence evidence

Android A0 adds unmodified Media3 1.8.0 plus its Guava runtime dependencies.
The Android scanner uses JourneyApps and ZXing for offline QR decoding.
Exact Maven artifact pins and source locations are in
[`licenses/android-streaming-dependencies.json`](../licenses/android-streaming-dependencies.json).
The full Apache-2.0 text and attribution/source index are bundled in About →
Android streaming licenses and included by the release inventory. See
[the decoder decision and reproducible dependency check](android-streaming.md#dependencies-and-notices).
Historical frozen release packages retain their original inventory.

## Application source and attribution

The [CrossAmp Code License 2.0](../LICENSE) covers the current original code.
See [NOTICE.md](../NOTICE.md) for scope, separate artwork and upstream terms.
Keep rc.2 and rc.3 under their original MIT terms and rc.4 under MPL-2.0.
Keep rc.5 and rc.6 under their original 1.0 code and artwork terms.
Do not relabel or replace previously published binaries or source packages.
Preserve existing notices. Include a VargaJoe copyright line on original project
code and `SPDX-License-Identifier: LicenseRef-CrossAmp-2.0` on new first-party source files.
Do not add project authorship to external or generated files.

Use a new version and build number for a future release. Update the displayed
version in `lib/services/release_metadata.dart` with the pubspec. Commit the
reviewed inputs first. Review new public files explicitly in
`tools/public-source-files.txt`. The exporter reads committed blobs from HEAD,
includes the [project README](../README.md), the [build guide](public-source.md)
and the reviewed public documentation, and records SOURCE_REVISION.
It omits all Git history, internal docs, release staging, website and signing
configuration. Never publish an archive of the whole development checkout.

```powershell
python -B tools/export_public_source.py
python -B tools/export_public_source.py --verify build/public-source/CrossAmp-source.zip
python -B -m unittest discover -s tests -p test_public_source.py
```

Check the actual ZIP for secrets, notice completeness and a fresh extraction
before distribution. The selector `tools/prepare_beta_release.py` requires
an exact source export from the verified binary build commit. Ship all six
files together: portable player, installer, APK, `CrossAmp-source.zip`,
dependency materials and SHA256SUMS.txt. The private audit companion remains
internal. Keep the matching sources accessible for each published version.
See the [website instructions](../website/README.md). Local export does not
publish files, alter repository visibility or authorize a release.

## Dependency inventory

Dependencies keep their own terms. A build
that runs successfully is not evidence that its distribution obligations have
been satisfied.

Generate a review inventory from the repository root after resolving dependencies
and building the intended release artifacts:

```powershell
python tools/release_inventory.py --output build/release-readiness/audit
# A single-platform audit is also supported:
python tools/release_inventory.py --platform windows --output build/release-readiness/windows-audit
```

Python 3.11+, Cargo, the locked offline Cargo cache, `pubspec.lock`, Dart package
configuration/graph and Flutter SDK cache are required. The generator performs no
network downloads. Dependency-resolution errors fail explicitly. Missing licence,
source, artifact or replacement evidence becomes a machine-readable blocker.

The output contains:

- `sbom.spdx.json`: SPDX 2.3 dependency metadata, versions and available checksums.
- `THIRD_PARTY_NOTICES.txt` and `notices/`: an index and full copied licence texts,
  including generated Flutter artifact notices.
- `source-obligations.json`: platform/scope classification, artifact and asset
  hashes, source materials, recipes and unresolved obligations.
- `source/materials/`: available checksum-verified MPL crate archives and native
  source/patch/recipe evidence. This is a collection of materials, not a certified
  standalone application source bundle.

Cargo runtime dependencies are traced from `rust_lib_cross_amp` for Windows and
Android separately; build and development dependencies are distinguished. Dart
runtime dependencies come from the resolved package graph, not from every package
in the cache. Licence-file fallback is necessary for crates such as `allo-isolate`
whose metadata omits the licence field. Text classification is review evidence;
Package license conclusions remain `NOASSERTION`. The inventory pins the original mark, three presets and grid texture by hash and embeds both CrossAmp license texts in SPDX.

Small checked-in fallback texts under `licenses/evidence/` are bound to each
checksum-verified crate's published Git revision, exact upstream Cargo manifest
and notice hashes. Flutter's official aggregate declarations and the exact NDK
libc++ section use opaque SPDX `LicenseRef` entries with complete extracted text;
an aggregate is not reduced to a guessed AND/OR licence expression. NDK version
and libc++ GNU build identifiers bind stripped APK runtime evidence to its local
toolchain origin; this is provenance evidence, not a binary rebuild certificate.

Review each blocker against the exact staged package. The generator deliberately
reports `release_ready: false`; it does not certify legal compliance or authorize
publication. Existing build trees can contain obsolete source files, so stage
packages from a clean directory and rerun the audit after the final build.

## Material obligations

New Windows builds use a separately source-built LGPL-2.1-or-later audio CLI.
Its exact source, runtime sources, build recipe and notices are verified together;
see [FFmpeg source build](ffmpeg-source-build.md). Full application/publication
qualification remains separate. Historical RC packages retain a different binary:

The historical Windows Gyan FFmpeg 7.1.1 essentials executable is GPLv3 and statically
incorporates external libraries. Its GPL text and upstream FFmpeg commit link do
not prove that the exact complete corresponding source, dependency sources and
build scripts are available. Preserve a release blocker until this route is
verified. A source server may be separate when recipients have clear equivalent
access directions; the distributor remains responsible for availability.
[GPLv3 section 6](https://www.gnu.org/licenses/gpl-3.0.html),
[FFmpeg legal guidance](https://ffmpeg.org/legal.html).

CrossAmp invokes FFmpeg through its normal CLI and receives ordinary PCM through a
pipe. GNU guidance describes such communication as normally occurring between
separate programs. Whether a particular arrangement is an aggregate or a combined
work is a legal question; bundling this executable does not by itself establish
that CrossAmp must adopt GPL. [GNU FAQ](https://www.gnu.org/licenses/gpl-faq.en.html#MereAggregation).

projectM is LGPL-2.1-or-later. The project notice exercises the LGPL3 option for the
library containing Apache-2.0 ETC1 code. Preserve the complete notices, exact
modified library source and build materials, and an effective replacement or
relinking route. See [source and relinking](release-source-relinking.md),
[projectM COPYING](https://github.com/projectM-visualizer/projectm/blob/v4.1.8/COPYING)
and [LGPL3](https://www.gnu.org/licenses/lgpl-3.0.en.html).

Symphonia and its selected codec/format crates are MPL-2.0. Recipients must be told
where to obtain the covered source, preserving its MPL terms. The generator copies
available exact `.crate` archives after checking Cargo.lock checksums. This does
not require relicensing surrounding CrossAmp files under MPL.
[MPL2 section 3](https://www.mozilla.org/en-US/MPL/2.0/).

The five bundled projectM regression presets retain their source bytes and LGPL
attribution. The three CrossAmp presets and deterministic grid texture use the
[artwork license](../licenses/CrossAmp-artwork.txt). Their provenance is documented in
[`assets/visualizations/NOTICE.md`](../assets/visualizations/NOTICE.md). The source manifest
records the original presets and texture alongside the upstream files.
Renderer licensing does not grant redistribution rights
for separately obtained community presets, textures or Winamp skins. User imports
are not a release asset pack.

The exact SOIL2/image-helper/ETC1 source and notices are now verified together in
the [vendored-source record](projectm-vendored-sources.md). The owner-approved
no-PVR source derivation excludes the older decoder, helper and native PVR paths;
only the verified clean archive and its sanitizer/origin hashes are distributed.
Fresh library/runtime qualification remains separate. The staged Windows package includes the
Microsoft Visual C++ x64 release CRT. The owner's individual-project eligibility
is confirmed; new staging binds unmodified files to the compiler installation and
includes complete [runtime terms](windows-crt-redistribution.md). See the exact staged
evidence and open boundaries in the [validation ledger](release-validation.md).

Original branding and approved website artwork have separate provenance records
in the [brand rights registry](../assets/branding/rights-registry.md) and
[website media record](../website/media/README.md). Keep the artwork license and
attribution with current assets. Brand selection does not resolve the
documented name/rights checks.

Keep public inventory fields free of personal cache paths, imported libraries,
stream credentials, signing material and local logs. See [privacy](privacy.md)
and the [licence directory index](../licenses/README.md).
