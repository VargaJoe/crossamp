# CrossAmp brand guide

Owner approved **CrossAmp + Signal gate** on 2026-10-11. This approval selects
the product/publisher brand and authorizes its consistent app/web/platform
integration. It does not represent trademark clearance, company formation,
public hosting approval or complete release qualification.

## Identity

- Product and publisher brand: **CrossAmp**, without a "Project" suffix.
- HU tagline: **Klasszikus lejátszóélmény, új platformokon.**
- EN tagline: **Classic player feel, new platforms.**
- Primary signal green: **#a7ef74**.
- Primary dark background: **#10151a**.
- Light text: **#e7efe4**; muted text: **#adbdba**.
- First release: free hobby release, with no payment/donation infrastructure.

The visual direction recalls the classic music-player era while remaining an
independent identity. No copied Winamp lightning mark, font or skin bitmap is
part of this branding. Imported `.wsz`, `.milk` and texture bytes are independent
content and must retain their original files and licensing.

## Canonical geometry

`crossamp-mark.svg` is the single editable geometry master: a 64 × 64 viewBox,
an open rounded frame and the same three signal bars as the accepted concept.
Eight-unit strokes become two pixels at 16px; bars are centered at x=20/32/44
to retain separation. The original unmodified concept remains under
`concepts/signal-gate.svg` as provenance, not a second active mark.

`crossamp-mark.png` is the transparent 512 × 512 UI image used by About.
`crossamp-app-icon.svg/.png` add the dark rounded icon canvas. Use the green
mark on dark backgrounds; use `crossamp-mark-mono.svg` with a dark/black color
on light backgrounds. Do not use pale green alone on white or add gradients,
lightning motifs, extra bars or a different platform-specific symbol.

Preserve a margin of at least one stroke width where the mark is used outside
platform icon masks. Android adaptive artwork uses its required safe inset:
the unchanged 64-unit master centered inside a 108-unit viewport with a 22-unit
translation. Platform masks/backgrounds may differ; the signal geometry does not.

## Generated outputs

| Surface | Export |
| --- | --- |
| Windows app, taskbar and installer | `windows/runner/resources/app_icon.ico`: 16/24/32/48/64/128/256px |
| Windows ICO compatibility | 32-bit DIB + alpha/AND masks for 16–128px; PNG-compressed 256px frame |
| Android legacy launcher | mdpi/hdpi/xhdpi/xxhdpi/xxxhdpi PNGs at 48/72/96/144/192px |
| Android adaptive launcher | API 26 XML: same vector foreground + dark color background |
| Android themed monochrome | API 33 XML: same white-alpha geometry for OS tinting |
| Android pre-31 startup | Centered 96dp vector on dark background |
| Android 31+ startup | Safe-inset static mark, dark system splash, day/night styles |
| Website header | `crossamp-mark.svg`, with system-font CrossAmp wordmark |
| Website favicon | 16/32/48px `favicon.ico`, SVG icon and 180px touch icon |
| Website previews | `crossamp-social-en.png` and `crossamp-social-hu.png`, 1200 × 630px, plus self-contained SVGs |
| GitHub social preview | `crossamp-github.png`, 1280 × 640px, English, under 1 MB |
| Review evidence | `brand-preview.png`, including primary/mono and small-size views |

The public beta downloads are for Windows x64 and Android ARM64. The touch
icon is a web asset. The cards use the player and equalizer from the
[sample Flutter render](../../docs/screenshots/android-player.png) shown in
the README. `social-cards.mjs` pins the source hash and crop. Review both
panels and the sample title before accepting a new render.

## Reproduce and verify

Use Node.js and Sharp. No font files or remote media are downloaded. The script
uses an installed system-font stack only when rasterizing the social/review text.
If Sharp is not discoverable from the checkout, set a task-specific module path:

```powershell
$env:CROSSAMP_SHARP_DIR = '<bundled runtime node_modules directory>'
node assets/branding/export-brand.mjs
node assets/branding/verify-brand.mjs
node website/build.mjs
node website/verify.mjs
```

`export-brand.mjs` derives Android paths from the SVG master, writes fixed
allowlisted app/web resource destinations and records SHA-256 values in
`export-manifest.json`. It does not alter imported skins/presets, app identifiers,
copyright attribution or release versions. `verify-brand.mjs` checks the recorded
hashes, PNG sizes/alpha, ICO entries, Android path/color identity and splash
references. Native compiled-resource and physical-device behavior remain part
of the parent production build/manual acceptance, not a claim of the image export.

## Rights and publication status

The original master, concepts and derived artwork use the
[CrossAmp artwork license](../../licenses/CrossAmp-artwork.txt) with VargaJoe
attribution. See the [rights registry](rights-registry.md) for the asset list.
Known earlier CrossAmp uses remain documented; owner selection is not legal name
clearance. The [website build guide](../../website/README.md) covers the public
beta downloads. Running the brand export only updates local assets.
