# CrossAmp bilingual download site — local preparation

Buildless HTML/CSS/ES modules, no dependency install or external fonts. HU is the
default; `?lang=en` opens EN. Language changes do not use cookies or storage.
The owner approved CrossAmp + Signal gate on 2026-10-11, with the nostalgic
cross-platform tagline.
Header/favicon/social/app/native assets derive from the same geometry master.
Known name collisions remain documented; the approval is not trademark clearance.
The website builds into ordinary static files. The local release site keeps
its same-origin download routes; app publication requires separate qualification.
The first release is free. `brand.html` presents only the CrossAmp name and final
Signal gate identity, with usable logo downloads. Earlier concepts, unselected
names and internal brand records remain in `assets/branding/`; they are excluded
from both website build modes and from the website archive. See
`assets/branding/brand-guide.md` for accepted colors, provenance and export recipes.

## Presentation build

From the repository root, with Node.js 22 on PATH:

```powershell
node website/build.mjs --site-only
node website/verify.mjs --site-only
node website/preview.mjs 4174 --site-only
```

Open `http://127.0.0.1:4174/` and switch HU/EN. This mode creates
`website/dist-site/` with four pages and the approved brand/media assets.
It never reads the release manifest or staged downloads, so every download
control stays disabled. `/release-manifest.json` and `/downloads/` return 404.
It preserves `website/dist/` and local release staging. The generated directory
is ignored. Stop the owned preview with Ctrl+C.

## Local release build

To include verified packages from local release staging:

```powershell
node website/build.mjs
node website/verify.mjs
node website/preview.mjs 4173
```

After the actual release packages have been verified, prepare the local site ZIP
with `python tools/package_website.py`. It rebuilds/checks the website, rechecks
download hashes and archives only the explicit output allowlist. The ZIP and
size/SHA256 receipt stay under ignored `build/release-readiness/`. It is a local
handoff archive; hosting/provider routing and anonymous HTTPS remain unqualified.

Open `http://127.0.0.1:4173/` and `/brand.html`. Preview binds loopback,
serves only generated `website/dist/`, rejects hidden/traversal/symlink paths,
and sends a local-only content security policy. Stop the owned server with Ctrl+C.
`dist/` is generated and ignored; the build replaces only that exact directory.
It copies the original repository MIT license without changing VargaJoe attribution.
The home gallery uses the approved, unaltered native Windows texture render.
Only `media/texture.png` and its `media/rights.json` provenance are copied;
`website/media/README.md` records lossless pixel identity and source/PNG hashes.
Unlisted screenshots and gray fallback captures are excluded. The image is one
verified frame from original CrossAmp MIT content, not universal compatibility.
`verify.mjs` checks bilingual text coverage, generated local links, original
license equality, unsafe manifest rejection and the preview HTTP boundary. Its
separate loopback preview process is always stopped; it is not browser visual QA.

The home page includes a direct Windows-installer shortcut, separate installer
and portable guidance, Android file-picker/local-copy behavior, data-preserving
update instructions and a bilingual candidate changelog. The guide distinguishes
the historical Android build 1→2 device test from the unrun build 3 phone test.
Preset-folder import includes PNG/JPEG textures; Android's `.milk` file picker
does not collect accompanying textures. Full application source publication is
not implied by the partial source companion download.

## Release manifest contract

The release preparation tool should generate ignored
`website/public/release-manifest.json` and actual files in
`website/public/downloads/`. Build copies the manifest and only its available,
verified primary and supplement files into `dist/`; unrelated or pending files
are not served. It hashes every advertised file before copying and again in the
output, and fails on missing file, size/hash/type mismatch. The served manifest
is rebuilt from an allowlist of public fields, not copied from internal receipts.
Missing
manifest is an intentional partial-preparation build with all downloads disabled.
Invalid manifests fail the build rather than turning into a release-ready site.

`release-manifest.example.json` is a pending-only shape reference and is never
automatically copied into the served output. Schema version 1:

```json
{
  "schemaVersion": 1,
  "version": "0.1.0-rc.1",
  "channel": "release-candidate",
  "qualification": "partial",
  "generatedAt": "<ISO timestamp>",
  "artifacts": [{
    "platform": "windows-x64",
    "status": "available",
    "file": "downloads/<actual safe filename>.zip",
    "filename": "<same filename>.zip",
    "bytes": "<positive integer, not a string>",
    "sha256": "<64 hexadecimal characters>",
    "artifactVerified": true,
    "qualification": "partial",
    "evidence": {
      "testedAt": "<ISO timestamp>",
      "summary": {"hu": "<bounded evidence>", "en": "<bounded evidence>"}
    }
  }],
  "supplements": [
    {"kind": "windows-installer", "status": "pending"},
    {"kind": "corresponding-source", "status": "pending"},
    {"kind": "third-party-notices", "status": "pending"}
  ]
}
```

The example above is illustrative and deliberately not a usable release file.
Qualification values: `pending`, `partial`, `qualified`. Available artifacts
must have their own `partial` or `qualified` status. Platforms: `windows-x64`
(`.zip`) and `android-arm64` (`.apk`), one entry per platform. Pending entries
need only platform/status.

`supplements` is optional and defaults to an empty array. Each available entry
uses `kind` instead of `platform`, plus exactly the same status, file, filename,
bytes, sha256, artifactVerified, qualification and evidence fields as a primary
file. Supported unique kinds and suffixes:

| Kind | File suffix | Purpose |
| --- | --- | --- |
| `windows-installer` | `.exe` | Separate Windows x64 installer |
| `corresponding-source` | `.zip` / `.tar.gz` | Source and rebuild/relinking companion |
| `third-party-notices` | `.txt` / `.md` / `.json` / `.zip` | Licenses and attribution notices |

These stay separate from the two primary platform rows. Their UI evidence always
identifies local candidate preparation and incomplete public-release qualification.
A hash proves file identity, not license compliance or complete corresponding
source. Supplement contents need their own audit before `artifactVerified: true`.

Relative `downloads/<basename>` paths only; external URLs, traversal, duplicated
platforms/kinds, case-insensitive filename collisions and unverified metadata are
rejected. Both timestamps must be ISO date-times. Public evidence is bounded to
1200 characters per language and rejects obvious absolute-private-path or
credential markers; it still requires human review for sensitive content.
Unknown input fields are stripped from the served manifest, whose `publication`
is always `local-only`. Sample manifests, staging receipts and unlisted staging
files are not included. Source/output/brand symlinks and output junctions are
rejected before recursive output replacement.
The browser additionally requires an HTTP HEAD response with matching
Content-Length before enabling a link. A verified artifact is not a claim of
complete release qualification. No-JavaScript rendering keeps downloads disabled.

## Review checks

- HU/EN on home, privacy, legal and brand; EN query preserved between pages.
- Final identity files are downloadable; concept/name archives, internal brand
  records and the old `/brand-concepts.html` route are absent from output.
- At narrow widths, menu, table scrolling, download cards and language controls.
- Keyboard skip link, menu Escape, focus visibility, FAQ and checksum disclosures.
- Missing/invalid manifest and missing artifact visibly disable affected downloads.
- Generated candidate files show correct filename, size, hash and bounded evidence.
- Installer/source/notices supplements stay separate, show their own checksums,
  and never imply public release or complete source/license qualification.
- No universal device/skin/preset claims; Android remote audio is unsupported.
- `.wsz` and `.milk`/textures stay original; `.wal` is unsupported. Community links
  are external sources, not a redistribution license; packs are not mirrored.
- Legal/privacy pages, original MIT attribution, publisher/contact gaps and no
  accounts, cookies, analytics, payments, donations or remote font requests.

Remaining gates: final rights/name checks, release
qualification and public publisher/support/hosting details. Browser QA belongs
to the integration handoff; a successful static build alone is not visual QA.
