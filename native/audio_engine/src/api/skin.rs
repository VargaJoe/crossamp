// audio_engine/src/api/skin.rs
// Flutter bridge API for the skin_engine crate.

use anyhow::Result;
use flutter_rust_bridge::frb;

/// A single bitmap extracted from a skin.
pub struct BitmapDto {
    /// Raw RGBA bytes (4 bytes per pixel, row-major).
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

/// Core and extended bitmaps for a loaded Winamp skin.
pub struct SkinDataDto {
    pub main_bmp:  BitmapDto,
    pub cbuttons:  BitmapDto,
    pub title_bar: BitmapDto,
    pub pos_bar:   BitmapDto,
    pub numbers:   BitmapDto,
    pub play_paus: BitmapDto,
    pub shuf_rep:  BitmapDto,
    pub volume:    BitmapDto,
    pub balance:   BitmapDto,
    pub eq_main:   BitmapDto,
    pub pledit:    BitmapDto,
    pub monoster:  BitmapDto,
    pub text:      BitmapDto,
}

/// Load and parse a `.wsz` skin file from the given absolute path.
/// Every missing asset slot is filled with a fallback so all expected bitmaps are always present.
#[frb(sync)]
pub fn load_skin_from_file(path: String) -> Result<SkinDataDto> {
    let skin = skin_engine::load_skin(&path)
        .map_err(|e| anyhow::anyhow!(e))?;
    Ok(skin_to_dto(skin))
}

/// Parse a `.wsz` skin from raw bytes.
#[frb(sync)]
pub fn load_skin_from_bytes(data: Vec<u8>) -> Result<SkinDataDto> {
    let skin = skin_engine::parser::parse_wsz_bytes(&data)
        .map_err(|e| anyhow::anyhow!(e))?;
    Ok(skin_to_dto(skin))
}

fn bitmap_to_dto(bm: &skin_engine::SkinBitmap) -> BitmapDto {
    BitmapDto { rgba: bm.rgba.clone(), width: bm.width, height: bm.height }
}

fn skin_to_dto(skin: skin_engine::SkinData) -> SkinDataDto {
    use skin_engine::SkinAsset::*;
    SkinDataDto {
        main_bmp:  bitmap_to_dto(skin.get(MainBmp)),
        cbuttons:  bitmap_to_dto(skin.get(CButtons)),
        title_bar: bitmap_to_dto(skin.get(TitleBar)),
        pos_bar:   bitmap_to_dto(skin.get(PosBar)),
        numbers:   bitmap_to_dto(skin.get(Numbers)),
        play_paus: bitmap_to_dto(skin.get(PlayPaus)),
        shuf_rep:  bitmap_to_dto(skin.get(ShufRep)),
        volume:    bitmap_to_dto(skin.get(Volume)),
        balance:   bitmap_to_dto(skin.get(Balance)),
        eq_main:   bitmap_to_dto(skin.get(EqMain)),
        pledit:    bitmap_to_dto(skin.get(Pledit)),
        monoster:  bitmap_to_dto(skin.get(Monoster)),
        text:      bitmap_to_dto(skin.get(Text)),
    }
}
