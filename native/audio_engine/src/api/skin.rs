// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

// audio_engine/src/api/skin.rs
// Flutter bridge API for the skin_engine crate.

use anyhow::Result;

/// A single bitmap extracted from a skin.
pub struct BitmapDto {
    /// Raw RGBA bytes (4 bytes per pixel, row-major).
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

/// Core and extended bitmaps for a loaded Winamp skin.
pub struct SkinDataDto {
    pub visualizer_colors: Vec<u32>,
    pub playlist_normal: u32,
    pub playlist_current: u32,
    pub playlist_background: u32,
    pub playlist_selected_background: u32,
    pub main_bmp: BitmapDto,
    pub cbuttons: BitmapDto,
    pub title_bar: BitmapDto,
    pub pos_bar: BitmapDto,
    pub numbers: BitmapDto,
    pub play_paus: BitmapDto,
    pub shuf_rep: BitmapDto,
    pub volume: BitmapDto,
    pub balance: BitmapDto,
    pub eq_main: BitmapDto,
    pub pledit: BitmapDto,
    pub monoster: BitmapDto,
    pub text: BitmapDto,
}

/// Load and parse a `.wsz` skin file from the given absolute path.
/// Every missing asset slot is filled with a fallback so all expected bitmaps are always present.

pub fn load_skin_from_file(path: String) -> Result<SkinDataDto> {
    let skin = crossamp_skin::load_skin(&path).map_err(|e| anyhow::anyhow!(e))?;
    Ok(skin_to_dto(skin))
}

/// Parse a `.wsz` skin from raw bytes.

pub fn load_skin_from_bytes(data: Vec<u8>) -> Result<SkinDataDto> {
    let skin = crossamp_skin::parser::parse_wsz_bytes(&data).map_err(|e| anyhow::anyhow!(e))?;
    Ok(skin_to_dto(skin))
}

fn bitmap_to_dto(bm: &crossamp_skin::SkinBitmap) -> BitmapDto {
    BitmapDto {
        rgba: bm.rgba.clone(),
        width: bm.width,
        height: bm.height,
    }
}

fn skin_to_dto(skin: crossamp_skin::SkinData) -> SkinDataDto {
    use crossamp_skin::SkinAsset::*;
    SkinDataDto {
        visualizer_colors: skin.visualizer_colors.clone(),
        playlist_normal: skin.playlist_normal,
        playlist_current: skin.playlist_current,
        playlist_background: skin.playlist_background,
        playlist_selected_background: skin.playlist_selected_background,
        main_bmp: bitmap_to_dto(skin.get(MainBmp)),
        cbuttons: bitmap_to_dto(skin.get(CButtons)),
        title_bar: bitmap_to_dto(skin.get(TitleBar)),
        pos_bar: bitmap_to_dto(skin.get(PosBar)),
        numbers: bitmap_to_dto(skin.get(Numbers)),
        play_paus: bitmap_to_dto(skin.get(PlayPaus)),
        shuf_rep: bitmap_to_dto(skin.get(ShufRep)),
        volume: bitmap_to_dto(skin.get(Volume)),
        balance: bitmap_to_dto(skin.get(Balance)),
        eq_main: bitmap_to_dto(skin.get(EqMain)),
        pledit: bitmap_to_dto(skin.get(Pledit)),
        monoster: bitmap_to_dto(skin.get(Monoster)),
        text: bitmap_to_dto(skin.get(Text)),
    }
}
