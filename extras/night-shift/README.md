# CrossAmp — Night Shift

Night Shift pairs a midnight petrol faceplate with mint lettering, lime
transport lights and amber peaks. It covers the classic player, equalizer,
playlist and spectrum analyzer.

## Load the skin

Save [CrossAmp - Night Shift.wsz](CrossAmp%20-%20Night%20Shift.wsz) and
leave it zipped. On Windows, press **Ctrl+K** in CrossAmp. On Android,
open **More → Skins → Load Winamp skin**. Select the saved file.
Choose **Use CrossAmp default skin** to switch back.

## Artwork and license

The [generator](build.py) draws the controls, case, crescent, dot-matrix
alphabet and seven-segment digits from original pixel coordinates. The
player corner uses the project's [Signal gate](../../assets/branding/crossamp-mark.png)
at 16 pixels. See the [brand rights registry](../../assets/branding/rights-registry.md).
The skin contains no external skins, fonts, recordings or cover art.
CrossAmp draws playlist entries using the system font.

The generator and artwork are © 2026 VargaJoe. The [code license](../../LICENSE)
covers the generator. The [artwork license](../../licenses/CrossAmp-artwork.txt)
covers the skin and its artwork, including graphics produced by the generator.
The archive includes the artwork license as `LICENSE.txt`.

## Rebuild

From the repository root, use Python 3 with Pillow installed. The reference
build used Python 3.12 and Pillow 12.3.0.

```sh
python extras/night-shift/build.py
python -m zipfile -t "extras/night-shift/CrossAmp - Night Shift.wsz"
```

The script writes 13 RGB bitmap sheets, the playlist colors, the 24-color
analyzer palette and the license to the archive beside the script.
The [Rust loader](../../native/skin_engine/src/assets.rs) defines the
sheet dimensions. The [Flutter panels](../../lib/ui/skin/skin_panels.dart)
define the sprite positions and button states.
