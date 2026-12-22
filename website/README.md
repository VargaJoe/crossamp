# CrossAmp bilingual beta download site

## GitHub Releases · 0.1.0-rc.6+21

After `tools/prepare_beta_release.py` has prepared the verified release files,
build and check the static site from the repository root.

```powershell
node website/build.mjs --external-downloads --manifest website/releases/0.1.0-rc.6.json
node website/verify.mjs --external-downloads
node website/test-language-routing.mjs
node website/test-release-ui.mjs --manifest website/dist-external/release-manifest.json
node website/test-analytics.mjs
```

Netlify publishes only `website/dist-external/`. The GitHub release includes
the Windows portable ZIP, Windows installer, Android ARM64 APK, application
source, dependency materials and `SHA256SUMS.txt`. The external build pins
their links under `https://github.com/VargaJoe/crossamp/releases/download/v0.1.0-rc.6/`.
Legacy download settings cannot override these links.

The experimental Debian 12 amd64 package is optional. Include the verified
`CrossAmp-0.1.0-rc.6-linux-amd64.deb` in the manifest's `artifacts` with
`platform: "linux-amd64"`, `status: "available"` and `qualification: "partial"`.
Keep the other packages and source qualified. Alongside the primary dependency
metadata, `website/dependency-materials.json` must then include a `linux` object
with `filename` set to `CrossAmp-0.1.0-rc.6-linux-dependency-materials.zip`,
`bytes` and `sha256`. Include both Linux files in the release checksums.
Omitting both records removes the Linux download, guide and platform claims.

Both languages link the matching application source and dependency archives
with their SHA-256 values on the legal page. The home page links the source,
checksums, release page, repository and history. Earlier releases retain their
original file identities and historical link handling.

For a local check before release artifacts exist, run the presentation build
and `node website/verify.mjs --site-only`. The verifier exercises the GitHub
build in a disposable replica beneath `website/.verify-*/`. It checks both
languages, file selection and legacy settings without contacting GitHub.
Before publishing, check anonymous access to the repository, release and
all listed assets, and compare the downloaded bytes to the release records.
Local builds and tests do not establish remote availability.

Optional consent-based web analytics is described in [analytics.md](analytics.md).
It is disabled unless complete public build settings explicitly enable it.

## Search and sharing

`site-routing.mjs` defines the public paths and language origins.
`seo.mjs` renders page-specific titles, descriptions, canonical and reciprocal
language links, Open Graph and X cards, and home page application data.
English is the default for other languages. The public paths are `/`,
`/privacy`, `/legal` and `/brand` on each host. Each sitemap lists only its
own host. As with the pages, the English crawler files are at the output
root. The Hungarian host rewrites `/robots.txt` and `/sitemap.xml` to the
corresponding files in `hu/`. The loopback preview serves these files directly.

Regenerate the [sharing images](../assets/branding/brand-guide.md) with
`node assets/branding/export-brand.mjs` and check them with
`node assets/branding/verify-brand.mjs`. Only the two language variants go
into the site. The GitHub repository preview uses `crossamp-github.png`
separately. After publication check both hosts' crawler files, page source
and image URLs against the local build.

## Player showcase

The [media notes](media/README.md) identify each capture, original asset
and license. The monitor shows a Windows capture with the player above the
EQ and the full-height playlist docked beside them. The phone shows a separate
Android sample view. The optional 20-second movie loads on request. Its dialog offers
the skin and two presets as individual imports. These files are independent
of the three application packages and the release manifest.

When reviewing a build, check `/hu/` and `/en/` at narrow and wide widths.
Open the full-size images, then start the movie, seek, download the three imports
and dismiss the dialog with Escape. Focus should return to the play link
and audio should stop. With scripts disabled, the play link opens the MP4.
Check the browser network panel for zero movie requests before interaction.

## Historical rc.3 website copy — 2026-11-15

The Hungarian and English presentation focuses on the player and the free beta.
Image and brand licensing details live on `legal.html`, with direct links from
the visualization caption and brand page. The image attribution manifest and
dependency-only archive remain accessible. The rc.3 website distributes no
application source. Its copy preserves the released-package licenses.
Community import links describe optional player capabilities. Installation and
update instructions describe the direct APK route and retaining existing app data.
The compatibility table and release evidence retain the qualification limits.

Local validation passed both presentation and rc.3 external-download builds:
12 generated pages / 732 localized elements, 292 routing cases and the download
UI checks. Browser review covered desktop and 390px mobile layouts and the image
provenance link. The three live application URLs and file metadata, plus the
separate dependency URL, were retained. The local package and check receipts are
referenced by ignored `build/website-copy-polish-20261115/handoff.json`;
production publication remains an owner action.

## Historical rc.3 publication boundary

The public website distributes only three application choices: Windows portable,
Windows installer and Android APK. The rc.3 application source remains private
and stays outside the website build.
`applicationDownloads()` removes all non-application supplements before applying
environment URLs, copying files or generating the public release manifest. Old
source/notices/checksum environment settings cannot put those links back.

The legal page links a **dependency-only** source/notice archive. This is
not the CrossAmp source tree. Its reviewed filename, size and hash are pinned in
`website/dependency-materials.json`; see [the dependency kit](../docs/dependency-materials.md).
For rc.3, use the newly frozen dependency kit matching the selected release.
Set `CROSSAMP_DEPENDENCY_MATERIALS_URL` to that separately reviewed public archive
(including a file-key fragment where required) when the matching kit is not
bundled in `website/compliance/`. This is a fourth, separate build setting; it
never reuses the old `CROSSAMP_DOWNLOAD_SOURCE_URL` or adds an application card.
The older checked-in archive is not a substitute for a matching rc.3 kit. In
bundled mode the builder verifies/copies the matching frozen archive into
`compliance/`; missing or mismatched materials fail before replacing output.

The legal page embeds the current [CrossAmp Code License 1.0](../LICENSE)
and [artwork license](../licenses/CrossAmp-artwork.txt) separately from the
selected release. Earlier releases and previously published assets keep
their original terms. Third-party materials keep their respective licenses.

Use `applicationLicense: "LicenseRef-CrossAmp-1.0"` for releases under the
current code license. Both this identifier and `MPL-2.0` require a qualified
release and a qualified `CrossAmp-source.zip`. For external hosting supply
the reviewed source URL through `CROSSAMP_DOWNLOAD_APP_SOURCE_URL` or
`downloadPage`. The rc.4 configuration accepts only `MPL-2.0`. The rc.5 and rc.6 configurations
accept only `LicenseRef-CrossAmp-1.0`. The dependency metadata must match
the selected manifest. Update any hosting command pinned to an earlier manifest.

The historical private inventory is excluded from all website builds.


Static HTML/CSS/ES modules, no dependency install or external fonts. The builder
renders complete English files at the root and under `/en/`, and Hungarian files
under `/hu/`. These physical directories support the host routing: public pages
use unprefixed paths on the English `.eu` or Hungarian `.hu` domain.
Text, metadata, accessibility labels and native language links work
without JavaScript. The Hungarian source documents are build templates;
`localization.mjs` supplies the English copy. `site.js` only enhances menus,
language-link query/fragment retention and verified downloads. No cookie or
browser storage is used for language selection.
The owner approved CrossAmp + Signal gate on 2026-10-11, with the nostalgic
cross-platform tagline.
Header/favicon/social/app/native assets derive from the same geometry master.
Known name collisions remain documented; the approval is not trademark clearance.
The website builds into ordinary static files. The public beta uses external download pages; local bundled builds also support
same-origin download routes.
The first release is free. `brand.html` presents only the CrossAmp name and final
Signal gate identity, with usable logo downloads. Earlier concepts, unselected
names and internal brand records remain in `assets/branding/`; they are excluded
from both website build modes and from the website archive. See
`assets/branding/brand-guide.md` for accepted colors, provenance and export recipes.

## Historical rc.3 beta handoff and hosting

This handoff prepares **0.1.0-rc.3+16** for the public site at
[crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/), following the first public
beta **0.1.0-rc.2+4**. Preparation does not establish that rc.3 is already live.
Netlify hosts only the generated static website. Its three application download
links lead to the Windows portable ZIP, Windows installer and Android APK on
MEGA. The separate legal-page archive contains only dependency materials.
Anonymous MEGA downloads require fresh byte/hash checks against the exact
rc.3 manifest before publication.

The bilingual rc.3 copy covers the branded player and Windows component windows,
Android HTTP/HTTPS/ICY/HLS audio, Radio center, media library, ratings/history and
smart lists, system controls and private-LAN Device link, seek/focus/text fixes,
and offline karaoke with optional LRCLIB search, automatic stage following and
optional stage controls. Feature descriptions do not replace artifact evidence.
The retained build 2→4 phone update result and Windows visualization image are
historical proofs, not fresh rc.3 physical acceptance.

`main` is the publication branch; `develop` holds continuing development. Hosting
configuration is kept in the provider, with build command
`node website/build.mjs --external-downloads --manifest website/releases/0.1.0-rc.3.json`
and publish directory `website/dist-external`. Builds are normally stopped and
publishing locked; perform only a deliberate build/deploy for an approved update.
Do not enable continuous builds or change the free plan as part of a link update.
The owner handles MEGA upload, the approved branch promotion and actual Netlify
publication. Upload only `website/dist-external`, never the repository or private
application source. Local packaging and verification do not publish anything.

`crossamp.vargajoe.eu` serves English at `/`, `/privacy.html`, `/legal.html` and
`/brand.html`. The same unprefixed paths on `crossamp.vargajoe.hu` serve Hungarian
with an internal HTTP 200 rewrite to the physical `/hu/` files; the public address
stays on `.hu` without a language directory. Native HU/EN controls switch domains
and retain the current page; page navigation stays on the selected host.
Old `/en/` and `/hu/` URLs permanently redirect to the corresponding domain with
the prefix removed. The generated rules place language routing before generic
alias redirects; no `.hu` → `.eu` blanket 301 is emitted. DNS and the existing Netlify
HTTPS certificate cover both hosts. The original
[Netlify address](https://crossamp.netlify.app/) defaults to English.

Optional peer feedback can start after the own address works; see the
[five-minute beta guide](../docs/beta-testing.md). No recruited test group is
required to download the beta.

## Optional host redirects

External-download and bundled builds accept two public build environment settings:

| Setting | Value |
|---|---|
| `CROSSAMP_SITE_CANONICAL_URL` | HTTPS origin, for example `https://example.org` |
| `CROSSAMP_SITE_REDIRECT_HOSTS` | Comma-separated alias DNS hostnames, for example `example.net,www.example.net` |

The canonical origin accepts an optional root slash, with no path, query,
fragment, credentials or explicit port. Aliases contain hostnames only; spaces
around list items are accepted, case is normalized and duplicates are collapsed.
IPs, local/single-label hosts, empty entries, control characters, a canonical
hostname repeated as an alias and unknown `CROSSAMP_SITE_*` settings are rejected
before replacing previous output. Diagnostics name the setting without its value.

Normal builds always generate `_redirects` with language rules. Old unprefixed
`?lang=en` / `?lang=hu` links use HTTP 302 only when their language belongs to the
other production domain. The destination keeps the query and uses an unprefixed
page path; it does not redirect again on the correct domain. Same-domain language
queries retain that domain's default. Legacy query rules match a sole `lang`
parameter. Native language links point directly to the matching `.eu` or `.hu`
domain, work without JavaScript and do not need query matching. The script retains
additional query parameters and the current fragment when switching domains.
Legacy `/en`, `/hu` and their child paths use HTTP 301 to remove the prefix;
`/en/index.html` and `/hu/index.html` redirect to the matching domain's `/`.
Hungarian unprefixed page requests use HTTP 200 internal rewrites, leaving shared
root assets alone. All generic aliases still require a canonical origin. With both
configured, the builder appends rules such as:

```text
http://example.net/* https://example.org/:splat 301!
https://example.net/* https://example.org/:splat 301!
```

These optional generic aliases use forced 301 rules, including existing files.
The two production language hosts are excluded from this blanket alias behavior.
`:splat` preserves the path; Netlify forwards the original query because the
target adds no query. See [Netlify redirect options](https://docs.netlify.com/manage/routing/redirects/redirect-options/).
The domains must be assigned to the same Netlify site and DNS/managed HTTPS must
be ready. Local preview serves static files; it does not emulate Netlify routing.
Language routing requires no JavaScript.
`--site-only` ignores
all routing environment settings and never emits `_redirects`. The website
packager admits `_redirects` only when its bytes match the validated configuration.

## Presentation build

From the repository root, with Node.js 22 on PATH:

```powershell
node website/build.mjs --site-only
node website/verify.mjs --site-only
node website/preview.mjs 4174 --site-only
```

Inspect English at `http://127.0.0.1:4174/` and Hungarian at
`http://127.0.0.1:4174/hu/`. This mode creates
`website/dist-site/` with twelve pages (four root EN, four `/en/`, four `/hu/`)
and the approved brand/media assets. Native language controls point to the public
domains. The preview serves physical language directories; it does not emulate
host routing, internal rewrites or query redirect rules.
It never reads the release manifest or staged downloads, so every download
control stays disabled. `/release-manifest.json` and `/downloads/` return 404.
It preserves `website/dist/` and local release staging. The generated directory
is ignored. Stop the owned preview with Ctrl+C.

## Local release build

### Legacy external download pages (rc.3)

An available manifest entry may add `downloadPage`, an explicit public HTTPS
page URL, while retaining its exact filename, byte count, SHA256 and qualification
evidence. The download button opens that page in a separate tab and shows the
expected filename/checksum. The page is not fetched in the background and is
not treated as a directly downloadable binary. Public file-link fragments are
preserved; account credentials, local/IP targets and non-HTTPS URLs are rejected.

For a small website build with externally hosted packages:

```powershell
node website/build.mjs --external-downloads --manifest website/releases/0.1.0-rc.3.json
node website/verify.mjs --external-downloads
node website/test-release-ui.mjs --manifest website/dist-external/release-manifest.json
node website/preview.mjs 4175 --external-downloads
```

Use `website/releases/0.1.0-rc.3.json` for the exact rc.3 filenames, sizes and
expected local file hashes. The public manifest contains only the three
application choices. Their external download URLs can come from these build
environment variables:

| Release file | Environment variable |
|---|---|
| Windows portable ZIP | `CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL` |
| Windows installer | `CROSSAMP_DOWNLOAD_WINDOWS_SETUP_URL` |
| Android APK | `CROSSAMP_DOWNLOAD_ANDROID_APK_URL` |

The separate legal-page archive uses `CROSSAMP_DEPENDENCY_MATERIALS_URL`.
For the rc.3 external handoff, set it to the exact reviewed rc.3 dependency kit
unless that matching archive is bundled. This setting does not create a fourth
application download. Verify the kit's public downloaded bytes against
`website/dependency-materials.json` as well as the three application files.

Set the complete public page URLs, including file-key fragments, in the build
environment. These values become public links in the generated manifest; account
credentials do not belong here. If importing dotenv text, quote URLs containing
`#` so the fragment is retained. The builder reads process environment variables;
it does not load dotenv files automatically.

Environment values override an explicit manifest `downloadPage`. Supply all three
application variables unless an approved URL is already recorded in each entry.
Blank, malformed or unknown `CROSSAMP_DOWNLOAD_*` settings fail before replacing
existing output;
errors name the setting without printing its value. Other environment values
are not included in the public output. Local bundled and presentation-only
builds ignore download-link environment settings.

Changing a URL and rebuilding updates the link without a repository edit. If
the file bytes, filename or version change, update and verify the release
metadata too; a new link does not establish a new file's integrity. Remote bytes
have not been verified by this metadata build.

Run `node website/test-release-ui.mjs` for the shipped script's bounded VM logic
check: external links cause no background provider request, HU/EN labels and
checksums remain visible, and missing manifests clear old links. This is separate
from a real browser and remote download acceptance test.

The manifest path is relative to the repository root or absolute. This mode
writes `website/dist-external/` with the normalized manifest and website assets;
it includes no `downloads/` directory and does not require local native binaries.
Every available entry must have a valid external page before output is changed.
Existing `dist/` and `dist-site/` outputs are preserved. The default manifest path,
when `--manifest` is omitted, is `website/public/release-manifest.json`.

This build validates metadata and URL safety; it does not certify that the remote
page serves the expected bytes. Before publication, test each public link without
an owner login and compare the downloaded files to the manifest SHA256. Publish
only the application links in the download area; required dependency materials belong on the legal page. A page's transfer
limits, availability and privacy behavior belong to that external provider.

To create a small local handoff ZIP, with no native payloads:

```powershell
python -B tools/package_website.py --external-downloads --manifest website/releases/0.1.0-rc.4.json
```

Each website archive and its receipt go into a fresh
`build/release-readiness/website-packages/<run>/` directory. Existing archives
are retained. The latest external-only receipt is `website-external-package.json`
under `build/release-readiness/`. Packaging does not upload or publish the site.

### Packages served by the website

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
The image provenance file carries the complete artwork license with VargaJoe attribution.
The home gallery uses the approved, unaltered native Windows Stereo Aurora
capture. The build copies the listed media and `media/rights.json`.
`website/media/README.md` records the gallery frame's pixel identity and hashes.
Unlisted screenshots and gray fallback captures are excluded. The image is one
verified frame from original CrossAmp content. It does not imply universal compatibility.
`verify.mjs` checks bilingual text coverage, generated local links, the embedded
license texts against `LICENSE` and `licenses/CrossAmp-artwork.txt`, unsafe
manifest rejection and the preview HTTP boundary. Its
separate loopback preview process is always stopped; it is not browser visual QA.

The home page includes a direct Windows-installer shortcut, separate installer
and portable guidance, Android file-picker/local-copy behavior, data-preserving
update instructions and bilingual notes for the selected release. The guide preserves the
successful historical same-key Android build 2→4 retained-data trial on the
tested moto g72 without presenting it as an rc.4 update trial or broader device
coverage.
Preset-folder import includes PNG/JPEG textures; Android's `.milk` file picker
does not collect accompanying textures. The rc.4 dependency kit covers the
bundled libraries and replacement materials. The matching CrossAmp application
source is in a separate `CrossAmp-source.zip`.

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
(`.zip`), `android-arm64` (`.apk`) and, for rc.6, `linux-amd64` (`.deb`).
Use one entry per platform. Pending entries
need only platform/status.

`supplements` is optional and defaults to an empty array. Each available entry
uses `kind` instead of `platform`, plus exactly the same status, file, filename,
bytes, sha256, artifactVerified, qualification and evidence fields as a primary
file. Supported unique kinds and suffixes:

| Kind | File suffix | Purpose |
| --- | --- | --- |
| `windows-installer` | `.exe` | Separate Windows x64 installer |
| `corresponding-source` | `.zip` / `.tar.gz` | For MPL and CrossAmp Code License releases, only the qualified `CrossAmp-source.zip` application export |
| `third-party-notices` | `.txt` / `.md` / `.json` / `.zip` | Licenses and attribution notices |

These stay separate from the two primary platform rows. Their UI evidence identifies the tested scope for each file and the remaining
compatibility limits.
A hash proves file identity, not license compliance or complete corresponding
source. Supplement contents need their own audit before `artifactVerified: true`.

Relative `downloads/<basename>` paths only; external URLs, traversal, duplicated
platforms/kinds, case-insensitive filename collisions and unverified metadata are
rejected. Both timestamps must be ISO date-times. Public evidence is bounded to
1200 characters per language and rejects obvious absolute-private-path or
credential markers; it still requires human review for sensitive content.
Unknown input fields are stripped from the served manifest, whose build-provenance `publication`
is always `local-only`; that field records local generation, not live hosting status. Sample manifests, staging receipts and unlisted staging
files are not included. Source/output/brand symlinks and output junctions are
rejected before recursive output replacement.
For local application files the browser checks the HTTP HEAD response and
Content-Length before enabling a link. External files are requested only after
a click. With JavaScript disabled the application cards remain disabled and
the static release and license links are still available.

## Review checks

For focused static-language/domain checks, run
`node website/test-language-routing.mjs`. This reads rendered HTML without
executing browser JavaScript and checks the generated route precedence. Run
`node website/test-release-ui.mjs` for the separate download enhancement logic.
The mobile header exposes its native navigation when JavaScript is unavailable.

- Static English and Hungarian on home, privacy, legal and brand, with JavaScript disabled.
- `.eu` serves EN and `.hu` serves HU at unprefixed paths, with no visible language directory.
- Native HU/EN links switch domains and keep the page; internal links retain the selected host.
- Legacy language paths redirect once to the matching domain; sole opposite-language queries switch domains without loops.
- Final identity files are downloadable; concept/name archives, internal brand
  records and the old `/brand-concepts.html` route are absent from output.
- At narrow widths, menu, table scrolling, download cards and language controls.
- Keyboard skip link, menu Escape, focus visibility, FAQ and checksum disclosures.
- Missing/invalid manifest and missing artifact visibly disable affected downloads.
- Generated candidate files show correct filename, size, hash and bounded evidence.
- The installer keeps its own checksum; dependency-only legal materials are separate from the application download cards.
- No universal device/skin/preset claims; Android HTTP/HTTPS/ICY/HLS availability
  depends on the source and device decoders. Historical phone results and the
  gallery image are not fresh rc.3 physical acceptance.
- `.wsz` and `.milk`/textures stay original; `.wal` is unsupported. Community links
  are external sources, not a redistribution license; packs are not mirrored.
- Legal/privacy pages, original artwork attribution, publisher/contact gaps and no
  accounts, payments, donations or remote font requests. Analytics is optional,
  requires separate consent and remains disabled without complete build settings.

Remaining work: wider device/clean-machine acceptance, an eventual public
support channel and the chosen custom-domain setup. Browser QA belongs
to the integration handoff; a successful static build alone is not visual QA.
