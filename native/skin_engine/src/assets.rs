// skin_engine/src/assets.rs
// Asset slot definitions, the SkinData container, and fallback bitmap generation.

use std::collections::HashMap;

/// All bitmap slots that CrossAmp requires from a .wsz skin.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SkinAsset {
    MainBmp,
    CButtons,
    TitleBar,
    PosBar,
    Numbers,
    PlayPaus,
    ShufRep,
    Volume,
    Balance,
    EqMain,
    Pledit,
    Monoster,
    Text,
}

impl SkinAsset {
    /// The filename (lowercase) as stored inside the .wsz ZIP archive.
    pub fn filename(self) -> &'static str {
        match self {
            SkinAsset::MainBmp   => "main.bmp",
            SkinAsset::CButtons  => "cbuttons.bmp",
            SkinAsset::TitleBar  => "titlebar.bmp",
            SkinAsset::PosBar    => "posbar.bmp",
            SkinAsset::Numbers   => "nums_ex.bmp",
            SkinAsset::PlayPaus  => "playpaus.bmp",
            SkinAsset::ShufRep   => "shufrep.bmp",
            SkinAsset::Volume    => "volume.bmp",
            SkinAsset::Balance   => "balance.bmp",
            SkinAsset::EqMain    => "eqmain.bmp",
            SkinAsset::Pledit    => "pledit.bmp",
            SkinAsset::Monoster  => "monoster.bmp",
            SkinAsset::Text      => "text.bmp",
        }
    }

    /// All required slots in load order.
    pub fn all() -> &'static [SkinAsset] {
        &[
            SkinAsset::MainBmp,
            SkinAsset::CButtons,
            SkinAsset::TitleBar,
            SkinAsset::PosBar,
            SkinAsset::Numbers,
            SkinAsset::PlayPaus,
            SkinAsset::ShufRep,
            SkinAsset::Volume,
            SkinAsset::Balance,
            SkinAsset::EqMain,
            SkinAsset::Pledit,
            SkinAsset::Monoster,
            SkinAsset::Text,
        ]
    }

    /// Expected pixel dimensions for each slot (width × height).
    /// Used to generate correctly-sized fallback bitmaps.
    pub fn expected_size(self) -> (u32, u32) {
        match self {
            SkinAsset::MainBmp   => (275, 116),
            SkinAsset::CButtons  => (161,  18),
            SkinAsset::TitleBar  => (275,  14),
            SkinAsset::PosBar    => (248,  10),
            SkinAsset::Numbers   => ( 99,  13),
            SkinAsset::PlayPaus  => (  8,   9),
            SkinAsset::ShufRep   => (168,  28),
            SkinAsset::Volume    => ( 68,  417),
            SkinAsset::Balance   => ( 38,  422),
            SkinAsset::EqMain    => (275, 116),
            SkinAsset::Pledit    => (275, 116),
            SkinAsset::Monoster  => ( 56,  12),
            SkinAsset::Text      => (153,  18),
        }
    }
}

/// Raw RGBA bitmap for a single skin asset.
#[derive(Debug, Clone)]
pub struct SkinBitmap {
    /// Raw RGBA bytes (4 bytes per pixel, row-major).
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

impl SkinBitmap {
    pub fn new(rgba: Vec<u8>, width: u32, height: u32) -> Self {
        Self { rgba, width, height }
    }

    /// Solid-colour fallback: dark grey with a 1-px magenta border so it is
    /// visually obvious that the bitmap came from the fallback path.
    pub fn fallback(width: u32, height: u32) -> Self {
        let w = width as usize;
        let h = height as usize;
        let mut rgba = vec![0u8; w * h * 4];

        for y in 0..h {
            for x in 0..w {
                let i = (y * w + x) * 4;
                let border = x == 0 || y == 0 || x == w - 1 || y == h - 1;
                if border {
                    // 1-px magenta border
                    rgba[i]     = 255;
                    rgba[i + 1] = 0;
                    rgba[i + 2] = 255;
                    rgba[i + 3] = 255;
                } else {
                    // Dark grey interior
                    rgba[i]     = 40;
                    rgba[i + 1] = 40;
                    rgba[i + 2] = 40;
                    rgba[i + 3] = 255;
                }
            }
        }
        Self { rgba, width, height }
    }
}

/// All parsed bitmaps for a loaded skin.
#[derive(Debug)]
pub struct SkinData {
    pub bitmaps: HashMap<SkinAsset, SkinBitmap>,
}

impl SkinData {
    pub fn new(bitmaps: HashMap<SkinAsset, SkinBitmap>) -> Self {
        Self { bitmaps }
    }

    pub fn get(&self, asset: SkinAsset) -> &SkinBitmap {
        self.bitmaps
            .get(&asset)
            .expect("SkinData must always contain every SkinAsset slot")
    }
}
