// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

use std::collections::HashMap;

/// Bitmap sprite sheets used by classic Winamp skins.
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
    pub fn filename(self) -> &'static str {
        match self {
            Self::MainBmp => "main.bmp",
            Self::CButtons => "cbuttons.bmp",
            Self::TitleBar => "titlebar.bmp",
            Self::PosBar => "posbar.bmp",
            Self::Numbers => "nums_ex.bmp",
            Self::PlayPaus => "playpaus.bmp",
            Self::ShufRep => "shufrep.bmp",
            Self::Volume => "volume.bmp",
            Self::Balance => "balance.bmp",
            Self::EqMain => "eqmain.bmp",
            Self::Pledit => "pledit.bmp",
            Self::Monoster => "monoster.bmp",
            Self::Text => "text.bmp",
        }
    }

    /// Extended numbers take precedence; ordinary numbers remain a valid classic sheet.
    pub fn filenames(self) -> Vec<&'static str> {
        if self == Self::Numbers {
            vec!["nums_ex.bmp", "numbers.bmp"]
        } else {
            vec![self.filename()]
        }
    }

    pub fn all() -> &'static [Self] {
        &[
            Self::MainBmp,
            Self::CButtons,
            Self::TitleBar,
            Self::PosBar,
            Self::Numbers,
            Self::PlayPaus,
            Self::ShufRep,
            Self::Volume,
            Self::Balance,
            Self::EqMain,
            Self::Pledit,
            Self::Monoster,
            Self::Text,
        ]
    }

    /// Full sprite extents, including alternate states and slider thumbs.
    /// Reference: https://github.com/captbaritone/webamp/blob/master/packages/webamp/js/skinSprites.ts.
    /// Shorter classic sheets are padded, never stretched to these dimensions.
    pub fn expected_size(self) -> (u32, u32) {
        match self {
            Self::MainBmp => (275, 116),
            Self::CButtons => (136, 36),
            Self::TitleBar => (344, 86),
            Self::PosBar => (307, 10),
            Self::Numbers => (108, 13),
            Self::PlayPaus => (48, 9),
            Self::ShufRep => (92, 85),
            Self::Volume => (68, 433),
            Self::Balance => (47, 433),
            Self::EqMain => (275, 315),
            Self::Pledit => (280, 186),
            Self::Monoster => (56, 24),
            Self::Text => (155, 18),
        }
    }

    pub fn fallback(self) -> SkinBitmap {
        crate::fallback::generate(self)
    }
}

#[derive(Debug, Clone)]
pub struct SkinBitmap {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

impl SkinBitmap {
    pub fn new(rgba: Vec<u8>, width: u32, height: u32) -> Self {
        Self {
            rgba,
            width,
            height,
        }
    }

    /// Preserve every supplied pixel and fill only absent sheet area.
    pub fn padded(self, slot: SkinAsset) -> Self {
        let (min_w, min_h) = slot.expected_size();
        if self.width >= min_w && self.height >= min_h {
            return self;
        }
        let mut result = SkinBitmap::solid(
            self.width.max(min_w),
            self.height.max(min_h),
            [36, 39, 46, 255],
        );
        let fallback = slot.fallback();
        result.overlay(&fallback);
        result.overlay(&self);
        result
    }

    pub(crate) fn solid(width: u32, height: u32, color: [u8; 4]) -> Self {
        Self::new(color.repeat((width * height) as usize), width, height)
    }

    fn overlay(&mut self, source: &Self) {
        for y in 0..source.height.min(self.height) {
            let count = source.width.min(self.width) as usize * 4;
            let dest = (y * self.width) as usize * 4;
            let src = (y * source.width) as usize * 4;
            self.rgba[dest..dest + count].copy_from_slice(&source.rgba[src..src + count]);
        }
    }
}

/// Classic viscolor.txt order: background, dots, 16 spectrum colors (top to
/// bottom), 5 oscilloscope colors, peak. Values are opaque ARGB.
/// Reference: Webamp packages/webamp/js/baseSkin.json and components/VisPainter.ts.
pub const DEFAULT_VISUALIZER_COLORS: [u32; 24] = [
    0xff000000, 0xff182129, 0xffef3110, 0xffce2910, 0xffd65a00, 0xffd66600, 0xffd67300, 0xffc67b08,
    0xffdea518, 0xffd6b521, 0xffbdde29, 0xff94de21, 0xff29ce10, 0xff32be10, 0xff39b510, 0xff319c08,
    0xff299400, 0xff188408, 0xffffffff, 0xffd6d6de, 0xffb5bdbd, 0xffa0aaaf, 0xff949ca5, 0xff969696,
];

#[derive(Debug)]
pub struct SkinData {
    pub bitmaps: HashMap<SkinAsset, SkinBitmap>,
    pub visualizer_colors: Vec<u32>,
    /// Opaque ARGB values from pledit.txt, with classic defaults.
    pub playlist_normal: u32,
    pub playlist_current: u32,
    pub playlist_background: u32,
    pub playlist_selected_background: u32,
}

impl SkinData {
    pub fn new(bitmaps: HashMap<SkinAsset, SkinBitmap>) -> Self {
        Self {
            bitmaps,
            visualizer_colors: DEFAULT_VISUALIZER_COLORS.to_vec(),
            playlist_normal: 0xff00ff00,
            playlist_current: 0xffffffff,
            playlist_background: 0xff000000,
            playlist_selected_background: 0xff0000c6,
        }
    }

    pub fn get(&self, asset: SkinAsset) -> &SkinBitmap {
        self.bitmaps
            .get(&asset)
            .expect("SkinData must contain every SkinAsset slot")
    }
}
