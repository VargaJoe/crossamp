# CrossAmp runtime image

`stereo-aurora.png` is an unaltered 1280 × 720 Windows native-render capture of
`CrossAmp - stereo aurora.milk`, captured on 2026-11-06 Budapest time. The preset
and capture retain the [MIT License](../../assets/visualizations/licenses/CrossAmp-MIT.txt),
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

`rights.json` records the same provenance, attribution and complete MIT license
text. The site build copies only this PNG and the rights manifest, verifies the
PNG hash, and excludes this README and unlisted images. This is a single native
preset example, not a Flutter/Rust playback integration test, universal preset
compatibility claim, device qualification or release acceptance.
