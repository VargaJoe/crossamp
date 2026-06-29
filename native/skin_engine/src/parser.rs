// skin_engine/src/parser.rs
// ZIP extraction logic for .wsz skin archives.
//
// A .wsz file is a standard ZIP archive renamed with a .wsz extension.
// Files inside may use any capitalisation (e.g. "Main.bmp", "MAIN.BMP"),
// so all lookups are case-insensitive.

use std::collections::HashMap;
use std::io::{Cursor, Read};
use std::time::Instant;

use image::ImageReader;
use log::warn;

use crate::assets::{SkinAsset, SkinBitmap, SkinData};

/// Parse a `.wsz` file from raw bytes.
///
/// Returns a [`SkinData`] where every required [`SkinAsset`] slot is populated.
/// Missing bitmaps are replaced by a solid-colour fallback and a warning is logged.
///
/// # Errors
/// Returns an error string if the bytes cannot be opened as a ZIP archive.
pub fn parse_wsz_bytes(data: &[u8]) -> Result<SkinData, String> {
    let t0 = Instant::now();

    let cursor = Cursor::new(data);
    let mut archive = zip::ZipArchive::new(cursor)
        .map_err(|e| format!("Failed to open .wsz archive: {e}"))?;

    // Build a case-insensitive map: lowercase_filename → archive index
    let name_to_index: HashMap<String, usize> = (0..archive.len())
        .filter_map(|i| {
            archive.by_index(i).ok().map(|f| {
                // Strip leading directory components, lowercase
                let name = f
                    .name()
                    .split('/')
                    .last()
                    .unwrap_or(f.name())
                    .to_lowercase();
                (name, i)
            })
        })
        .collect();

    let mut bitmaps = HashMap::new();

    for &slot in SkinAsset::all() {
        let filename = slot.filename();

        let bitmap = match name_to_index.get(filename) {
            None => {
                warn!("skin_engine: '{}' not found in archive, using fallback", filename);
                let (w, h) = slot.expected_size();
                SkinBitmap::fallback(w, h)
            }
            Some(&idx) => {
                let mut file = archive
                    .by_index(idx)
                    .map_err(|e| format!("Failed to read '{filename}' from archive: {e}"))?;

                let mut raw = Vec::new();
                file.read_to_end(&mut raw)
                    .map_err(|e| format!("Failed to read bytes of '{filename}': {e}"))?;

                match decode_bmp_rgba(&raw) {
                    Ok(bm) => bm,
                    Err(e) => {
                        warn!("skin_engine: failed to decode '{}': {}; using fallback", filename, e);
                        let (w, h) = slot.expected_size();
                        SkinBitmap::fallback(w, h)
                    }
                }
            }
        };

        bitmaps.insert(slot, bitmap);
    }

    let elapsed_ms = t0.elapsed().as_millis();
    log::debug!("skin_engine: parsed .wsz in {}ms", elapsed_ms);

    Ok(SkinData::new(bitmaps))
}

/// Load and parse a `.wsz` skin from a file path on disk.
pub fn load_skin(path: &str) -> Result<SkinData, String> {
    let data = std::fs::read(path)
        .map_err(|e| format!("Cannot read skin file '{}': {}", path, e))?;
    parse_wsz_bytes(&data)
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

fn decode_bmp_rgba(raw: &[u8]) -> Result<SkinBitmap, String> {
    let cursor = Cursor::new(raw);
    let reader = ImageReader::new(cursor)
        .with_guessed_format()
        .map_err(|e| format!("Failed to guess image format: {e}"))?;

    let img = reader
        .decode()
        .map_err(|e| format!("Failed to decode image: {e}"))?;

    let rgba_img = img.to_rgba8();
    let width = rgba_img.width();
    let height = rgba_img.height();
    let rgba = rgba_img.into_raw();

    Ok(SkinBitmap::new(rgba, width, height))
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::{FileOptions, ZipWriter};

    /// Build a minimal valid BMP (1×1 pixel, pure red) as raw bytes.
    fn tiny_red_bmp() -> Vec<u8> {
        // BMP file header + DIB header + pixel data for a 1x1 RGB image.
        // We let the `image` crate encode it for accuracy.
        let img = image::RgbaImage::from_pixel(1, 1, image::Rgba([255, 0, 0, 255]));
        let mut buf = Vec::new();
        img.write_to(&mut Cursor::new(&mut buf), image::ImageFormat::Bmp)
            .expect("test BMP encode");
        buf
    }

    /// Create an in-memory .wsz archive that contains only `main.bmp`.
    fn wsz_with_main_bmp() -> Vec<u8> {
        let mut buf = Vec::new();
        {
            let cursor = Cursor::new(&mut buf);
            let mut zip = ZipWriter::new(cursor);
            let opts = FileOptions::<()>::default();
            zip.start_file("main.bmp", opts).unwrap();
            zip.write_all(&tiny_red_bmp()).unwrap();
            zip.finish().unwrap();
        }
        buf
    }

    #[test]
    fn parse_wsz_with_main_bmp_succeeds() {
        let data = wsz_with_main_bmp();
        let skin = parse_wsz_bytes(&data).expect("parse should succeed");
        let bm = skin.get(SkinAsset::MainBmp);
        // Our red 1×1 BMP
        assert_eq!(bm.width, 1);
        assert_eq!(bm.height, 1);
        assert_eq!(&bm.rgba[0..4], &[255, 0, 0, 255]);
    }

    #[test]
    fn missing_assets_get_fallback() {
        // Archive with NO files → all slots should fall back
        let mut buf = Vec::new();
        {
            let cursor = Cursor::new(&mut buf);
            let zip = ZipWriter::new(cursor);
            zip.finish().unwrap();
        }
        let skin = parse_wsz_bytes(&buf).expect("empty archive still parses");
        let bm = skin.get(SkinAsset::CButtons);
        let (ew, eh) = SkinAsset::CButtons.expected_size();
        assert_eq!(bm.width, ew);
        assert_eq!(bm.height, eh);
        // Fallback bitmaps are never empty
        assert!(!bm.rgba.is_empty());
    }

    #[test]
    fn case_insensitive_filename_lookup() {
        // Archive stores "MAIN.BMP" (uppercase) → should still map to MainBmp slot
        let mut buf = Vec::new();
        {
            let cursor = Cursor::new(&mut buf);
            let mut zip = ZipWriter::new(cursor);
            let opts = FileOptions::<()>::default();
            zip.start_file("MAIN.BMP", opts).unwrap();
            zip.write_all(&tiny_red_bmp()).unwrap();
            zip.finish().unwrap();
        }
        let skin = parse_wsz_bytes(&buf).expect("parse should succeed");
        let bm = skin.get(SkinAsset::MainBmp);
        assert_eq!(bm.width, 1);
        assert_eq!(bm.height, 1);
    }

    #[test]
    fn invalid_zip_returns_error() {
        let result = parse_wsz_bytes(b"this is not a zip file");
        assert!(result.is_err());
    }
}
