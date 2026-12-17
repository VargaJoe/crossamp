# CrossAmp media

## Player showcase

The homepage uses two original CSS device frames. Their display proportions
approximate a 24-inch widescreen monitor and a 6.5-inch phone. A Silkwave
frame serves as the background for a single Windows still. The player and EQ
sit on the left, with the full-height playlist docked on the right. Each
device image opens at full size. The screens show independent sessions.

| Published file | Origin |
| --- | --- |
| `windows-player.png` | A 1100 × 464 still from the running Windows app with Night Shift. The [capture tool](../../tool/showcase_capture.dart) verifies the panel bounds. The two 550 × 232 panels and 550 × 464 list are joined at native resolution without gaps or resampling. The list contains 13 mixes of Overdrive from the [original score](../../extras/showcase/overdrive.py). |
| `android-player.png` | Unchanged [README Flutter render](../../docs/screenshots/android-player.png) with fictional tracks in the default interface. It shows layout with sample data. No phone was recorded for this showcase. |
| `silkwave.webp` | Native Windows Silkwave frame with stereo input, scaled from 1280 × 720 to 800 × 450 and encoded as WebP. |
| `crossamp.mp4` | [Windows demo](../../extras/showcase/README.md) with the original Overdrive instrumental. H.264 and AAC, 1280 × 720, 25 fps, 20 seconds. |
| `night-shift.wsz` | [Night Shift](../../extras/night-shift/README.md), built from original pixel drawings. |
| `halo-drift.milk`, `silkwave.milk` | [Original presets](../../extras/showcase/README.md) with no texture dependencies. |

The build takes the Android image and the three imports directly from their
canonical repository locations. Its explicit file list excludes generators,
working media and documentation. [rights.json](rights.json) records the
published hashes and the [artwork license](../../licenses/CrossAmp-artwork.txt)
for the original media, © 2026 VargaJoe. Earlier copies retain their original terms.
The [Signal gate master](../../assets/branding/crossamp-mark.svg) supplies
the brand mark. The app code retains its own license.

## Stereo Aurora gallery

`stereo-aurora.png` is an unaltered 1280 × 720 Windows native-render capture of
`CrossAmp - stereo aurora.milk`, captured on 2026-11-06 Budapest time. The preset
and capture are covered by the [artwork license](../../licenses/CrossAmp-artwork.txt),
copyright (c) 2026 VargaJoe. The [original preset](../../assets/visualizations/NOTICE.md#crossamp-original-presets)
uses no external texture. No imported community content appears in this image.

The production `crossamp_visualizer.exe` rendered the unchanged preset through
its existing native IPC API. It received active 48 kHz stereo PCM decoded by the
repository FFmpeg executable from an original deterministic multitone/beat WAV.
The generated audio peaked below full scale and was not clipped. The capture
uses the native default-framebuffer BMP readback, without application chrome or
private paths. No application rebuild or synthetic image generation was used.

The exact source is
`build/website-stereo-aurora/diagnostic-playing-06.bmp`. The ignored evidence
directory contains `capture.py`, `generate-fixture.py`, the WAV and decoded PCM,
and `capture-receipt.json`, which records input hashes, active PCM counters,
rendered frames, capture hashes and clean renderer exit. The scripts derive from
the existing `build/idle-frame-probe.py` and the decoded PCM replacement harness
at `tests/user-projectm-replacement/harness/decoded_pcm_harness.cpp`.

Pillow saved the BMP directly as PNG. Reopening both confirmed identical size,
RGB mode and every decoded pixel byte. No crop, resize, retouching, brightness,
color adjustment or styling was applied. Both source BMP and final PNG were
visually inspected.

- Source BMP SHA-256: `fe9ae58b4555933270ed7c384d2df204e523cd40a7c15316cd7daf474748d1f9`
- PNG SHA-256: `a192217bef3e06fa9508db85a26325b6a8e4642800653c043267d7ae04c55acf`
- Decoded RGB SHA-256: `b376f7c80b836c5bbb954dd14884bd596ce3135432529cce1f420fe9e7b95798`

`rights.json` records the same provenance, attribution and complete artwork license
text. The build checks the PNG hash. The frame demonstrates this single preset
on the Windows renderer. Its scope excludes Flutter/Rust playback integration,
universal preset compatibility, device qualification and release acceptance.
