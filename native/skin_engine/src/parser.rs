// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Bounded, in-memory WSZ parsing. Archive paths are never extracted to disk.
use crate::assets::{SkinAsset, SkinBitmap, SkinData};
use image::{ImageFormat, ImageReader, Limits};
use std::collections::HashMap;
use std::io::{Cursor, Read};

pub const MAX_ARCHIVE_BYTES: usize = 16 * 1024 * 1024;
const MAX_ENTRIES: usize = 512;
const MAX_ENTRY_BYTES: u64 = 8 * 1024 * 1024;
const MAX_EXPANDED_BYTES: u64 = 64 * 1024 * 1024;
const MAX_DIMENSION: u32 = 2048;
const MAX_DECODED_BYTES: usize = 64 * 1024 * 1024;

/// Missing sheets use original generated artwork; supplied images are never rescaled.
/// Invalid archives or malformed supplied images return actionable errors.
pub fn parse_wsz_bytes(data: &[u8]) -> Result<SkinData, String> {
    if data.len() > MAX_ARCHIVE_BYTES {
        return Err("Skin archive exceeds the 16 MiB limit".into());
    }
    let mut archive = zip::ZipArchive::new(Cursor::new(data))
        .map_err(|e| format!("Failed to open .wsz ZIP archive: {e}"))?;
    if archive.len() > MAX_ENTRIES {
        return Err("Skin archive exceeds the 512-entry limit".into());
    }

    // Prefer a root entry over nested copies; ties preserve the first entry.
    let mut entries: HashMap<String, (usize, usize)> = HashMap::new();
    let mut expanded = 0u64;
    for i in 0..archive.len() {
        let file = archive
            .by_index(i)
            .map_err(|e| format!("Cannot read archive entry {i}: {e}"))?;
        if file.is_dir() {
            continue;
        }
        let filename = file
            .name()
            .map_err(|e| format!("Cannot read skin entry {i} name: {e}"))?;
        if file.size() > MAX_ENTRY_BYTES {
            return Err(format!("Skin entry '{filename}' exceeds the 8 MiB limit"));
        }
        expanded = expanded
            .checked_add(file.size())
            .ok_or("Skin expanded size overflow")?;
        if expanded > MAX_EXPANDED_BYTES {
            return Err("Skin archive exceeds the 64 MiB expanded limit".into());
        }
        let normalized = filename.replace('\\', "/");
        let depth = normalized.matches('/').count();
        let name = normalized
            .rsplit('/')
            .next()
            .unwrap_or("")
            .to_ascii_lowercase();
        match entries.get(&name) {
            Some((_, existing_depth)) if *existing_depth <= depth => {}
            _ => {
                entries.insert(name, (i, depth));
            }
        }
    }

    let mut bitmaps = HashMap::new();
    let mut loaded = 0;
    let mut decoded_bytes = 0usize;
    for &slot in SkinAsset::all() {
        let selected = slot
            .filenames()
            .into_iter()
            .find_map(|name| entries.get(name).map(|&(index, _)| (name, index)));
        let bitmap = if let Some((filename, index)) = selected {
            let raw = read_entry(&mut archive, index, MAX_ENTRY_BYTES)?;
            let bitmap = decode_bmp_rgba(&raw)
                .map_err(|e| format!("Invalid skin bitmap '{filename}': {e}"))?;
            loaded += 1;
            bitmap.padded(slot)
        } else {
            log::debug!(
                "skin_engine: missing {}, using generated fallback",
                slot.filename()
            );
            slot.fallback()
        };
        decoded_bytes += bitmap.rgba.len();
        if decoded_bytes > MAX_DECODED_BYTES {
            return Err("Skin images exceed the 64 MiB decoded limit".into());
        }
        bitmaps.insert(slot, bitmap);
    }
    if loaded == 0 {
        return Err("Archive contains no recognized classic skin bitmaps".into());
    }
    let mut skin = SkinData::new(bitmaps);
    if let Some(&(index, _)) = entries.get("pledit.txt") {
        let raw = read_entry(&mut archive, index, 64 * 1024)?;
        parse_playlist_colors(&String::from_utf8_lossy(&raw), &mut skin);
    }
    if let Some(&(index, _)) = entries.get("viscolor.txt") {
        let raw = read_entry(&mut archive, index, 64 * 1024)?;
        parse_visualizer_colors(&String::from_utf8_lossy(&raw), &mut skin);
    }
    Ok(skin)
}

pub fn load_skin(path: &str) -> Result<SkinData, String> {
    let file =
        std::fs::File::open(path).map_err(|e| format!("Cannot open skin file '{path}': {e}"))?;
    let mut data = Vec::new();
    file.take(MAX_ARCHIVE_BYTES as u64 + 1)
        .read_to_end(&mut data)
        .map_err(|e| format!("Cannot read skin file '{path}': {e}"))?;
    parse_wsz_bytes(&data)
}

fn read_entry(
    archive: &mut zip::ZipArchive<Cursor<&[u8]>>,
    index: usize,
    limit: u64,
) -> Result<Vec<u8>, String> {
    let file = archive
        .by_index(index)
        .map_err(|e| format!("Cannot open skin entry {index}: {e}"))?;
    let name = file
        .name()
        .map_err(|e| format!("Cannot read skin entry {index} name: {e}"))?
        .into_owned();
    if file.size() > limit {
        return Err(format!(
            "Skin entry '{name}' exceeds its {limit}-byte limit"
        ));
    }
    let mut raw = Vec::new();
    file.take(limit + 1)
        .read_to_end(&mut raw)
        .map_err(|e| format!("Cannot read skin entry '{name}': {e}"))?;
    if raw.len() as u64 > limit {
        return Err(format!(
            "Skin entry '{name}' exceeds its {limit}-byte limit"
        ));
    }
    Ok(raw)
}

fn decode_bmp_rgba(raw: &[u8]) -> Result<SkinBitmap, String> {
    let mut reader = ImageReader::with_format(Cursor::new(raw), ImageFormat::Bmp);
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_DIMENSION);
    limits.max_image_height = Some(MAX_DIMENSION);
    limits.max_alloc = Some(32 * 1024 * 1024);
    reader.limits(limits);
    let img = reader
        .decode()
        .map_err(|e| format!("BMP decode failed (maximum dimension {MAX_DIMENSION}): {e}"))?
        .to_rgba8();
    if img.width() == 0 || img.height() == 0 {
        return Err("Bitmap dimensions must be positive".into());
    }
    Ok(SkinBitmap::new(
        img.as_raw().clone(),
        img.width(),
        img.height(),
    ))
}

/// Each physical row owns its palette slot, even when that row is malformed.
/// Accept comma/whitespace-separated decimal RGB and the usual comment suffixes.
fn parse_visualizer_colors(text: &str, skin: &mut SkinData) {
    for (index, line) in text.lines().take(24).enumerate() {
        let line = line.trim_start_matches('\u{feff}');
        let line = line.split([';', '#', '/']).next().unwrap_or("").trim();
        let components: Vec<_> = line
            .split(|c: char| c == ',' || c.is_ascii_whitespace())
            .filter(|part| !part.is_empty())
            .collect();
        if components.len() != 3 {
            continue;
        }
        let rgb: Option<Vec<u8>> = components
            .iter()
            .map(|part| part.parse::<u8>().ok())
            .collect();
        if let Some(rgb) = rgb {
            skin.visualizer_colors[index] = 0xff000000
                | (u32::from(rgb[0]) << 16)
                | (u32::from(rgb[1]) << 8)
                | u32::from(rgb[2]);
        }
    }
}

fn parse_playlist_colors(text: &str, skin: &mut SkinData) {
    let mut in_text_section = false;
    for line in text.lines() {
        let line = line.trim().trim_start_matches('\u{feff}');
        if line.starts_with(';') || line.starts_with('#') || line.is_empty() {
            continue;
        }
        if line.starts_with('[') {
            in_text_section = line.trim_matches(['[', ']']).eq_ignore_ascii_case("text");
            continue;
        }
        if !in_text_section {
            continue;
        }
        if let Some((key, value)) = line.split_once('=') {
            let value = value
                .split(';')
                .next()
                .unwrap_or("")
                .trim()
                .trim_start_matches('#');
            if value.len() != 6 {
                continue;
            }
            if let Ok(rgb) = u32::from_str_radix(value, 16) {
                let argb = 0xff000000 | rgb;
                match key.trim().to_ascii_lowercase().as_str() {
                    "normal" => skin.playlist_normal = argb,
                    "current" => skin.playlist_current = argb,
                    "normalbg" => skin.playlist_background = argb,
                    "selectedbg" => skin.playlist_selected_background = argb,
                    _ => {}
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::{SimpleFileOptions, ZipWriter};
    fn bmp(w: u32, h: u32, color: [u8; 4]) -> Vec<u8> {
        let img = image::RgbaImage::from_pixel(w, h, image::Rgba(color));
        let mut raw = Vec::new();
        img.write_to(&mut Cursor::new(&mut raw), ImageFormat::Bmp)
            .unwrap();
        raw
    }
    fn wsz(files: &[(&str, &[u8])]) -> Vec<u8> {
        let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
        for (name, data) in files {
            zip.start_file(*name, SimpleFileOptions::default()).unwrap();
            zip.write_all(data).unwrap();
        }
        zip.finish().unwrap().into_inner()
    }
    #[test]
    fn numbers_only_classic_archive_preserves_digits() {
        let raw = bmp(90, 13, [222, 35, 17, 255]);
        let skin = parse_wsz_bytes(&wsz(&[("Skin/NUMBERS.BMP", &raw)])).unwrap();
        let numbers = skin.get(SkinAsset::Numbers);
        assert_eq!((numbers.width, numbers.height), (108, 13));
        for y in 0..13 {
            for x in 0..90 {
                let i = (y * 108 + x) * 4;
                assert_eq!(&numbers.rgba[i..i + 4], &[222, 35, 17, 255]);
            }
        }
        assert_eq!(skin.get(SkinAsset::EqMain).height, 315);
    }
    #[test]
    fn extended_digits_take_priority_regardless_of_archive_order() {
        let normal = bmp(90, 13, [255, 0, 0, 255]);
        let extended = bmp(108, 13, [0, 255, 0, 255]);
        for files in [
            vec![
                ("numbers.bmp", normal.as_slice()),
                ("nested/NUMS_EX.BMP", extended.as_slice()),
            ],
            vec![
                ("nested/NUMS_EX.BMP", extended.as_slice()),
                ("numbers.bmp", normal.as_slice()),
            ],
        ] {
            let skin = parse_wsz_bytes(&wsz(&files)).unwrap();
            assert_eq!(&skin.get(SkinAsset::Numbers).rgba[..4], &[0, 255, 0, 255]);
        }
    }
    #[test]
    fn nested_windows_paths_and_root_precedence() {
        let red = bmp(275, 116, [255, 0, 0, 255]);
        let green = bmp(275, 116, [0, 255, 0, 255]);
        let skin = parse_wsz_bytes(&wsz(&[
            ("MAIN.BMP", &red),
            ("nested\\Main.bmp", &green),
            ("nested\\CBUTTONS.BMP", &green),
        ]))
        .unwrap();
        assert_eq!(&skin.get(SkinAsset::MainBmp).rgba[..4], &[255, 0, 0, 255]);
        assert_eq!(&skin.get(SkinAsset::CButtons).rgba[..4], &[0, 255, 0, 255]);
    }
    #[test]
    fn shorter_valid_sheets_are_padded_without_resizing() {
        let raw = bmp(47, 422, [30, 40, 50, 255]);
        let skin = parse_wsz_bytes(&wsz(&[("balance.bmp", &raw)])).unwrap();
        let b = skin.get(SkinAsset::Balance);
        assert_eq!((b.width, b.height), (47, 433));
        assert_eq!(
            &b.rgba[(421 * 47 + 46) * 4..(421 * 47 + 46) * 4 + 4],
            &[30, 40, 50, 255]
        );
        assert_ne!(&b.rgba[422 * 47 * 4..422 * 47 * 4 + 4], &[30, 40, 50, 255]);
    }
    #[test]
    fn larger_valid_sheets_are_preserved() {
        let raw = bmp(300, 120, [30, 40, 50, 255]);
        let skin = parse_wsz_bytes(&wsz(&[("main.bmp", &raw)])).unwrap();
        assert_eq!(
            (
                skin.get(SkinAsset::MainBmp).width,
                skin.get(SkinAsset::MainBmp).height
            ),
            (300, 120)
        );
    }
    #[test]
    fn invalid_empty_and_unrelated_archives_fail() {
        assert!(parse_wsz_bytes(b"not zip").unwrap_err().contains("ZIP"));
        assert!(parse_wsz_bytes(&wsz(&[]))
            .unwrap_err()
            .contains("no recognized"));
        assert!(parse_wsz_bytes(&wsz(&[("readme.txt", b"hello")])).is_err());
        assert!(parse_wsz_bytes(&wsz(&[("main.bmp", b"bad bmp")]))
            .unwrap_err()
            .contains("main.bmp"));
    }
    #[test]
    fn oversized_archive_entry_and_dimensions_fail() {
        assert!(parse_wsz_bytes(&vec![0; MAX_ARCHIVE_BYTES + 1])
            .unwrap_err()
            .contains("16 MiB"));
        assert!(parse_wsz_bytes(&wsz(&[(
            "main.bmp",
            &vec![0; MAX_ENTRY_BYTES as usize + 1]
        )]))
        .unwrap_err()
        .contains("8 MiB"));
        let raw = bmp(MAX_DIMENSION + 1, 1, [0, 0, 0, 255]);
        assert!(parse_wsz_bytes(&wsz(&[("main.bmp", &raw)]))
            .unwrap_err()
            .contains("dimension"));
    }
    #[test]
    fn oversized_entry_count_fails() {
        let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
        for i in 0..=MAX_ENTRIES {
            zip.start_file(format!("{i}.txt"), SimpleFileOptions::default())
                .unwrap();
        }
        assert!(parse_wsz_bytes(&zip.finish().unwrap().into_inner())
            .unwrap_err()
            .contains("512-entry"));
    }
    #[test]
    fn playlist_palette_is_argb_case_insensitive_and_section_scoped() {
        let raw = bmp(90, 13, [1, 2, 3, 255]);
        let ini=b"[Other]\nNormal=999999\n[TeXt]\nnormal = #123aBC\nCurrent=456789\nNormalBG=102030 ; comment\nSelectedBG=AABBCC\n[Other]\nCurrent=999999";
        let skin =
            parse_wsz_bytes(&wsz(&[("numbers.bmp", &raw), ("SKIN/PLEDIT.TXT", ini)])).unwrap();
        assert_eq!(skin.playlist_normal, 0xff123abc);
        assert_eq!(skin.playlist_current, 0xff456789);
        assert_eq!(skin.playlist_background, 0xff102030);
        assert_eq!(skin.playlist_selected_background, 0xffaabbcc);
    }
    #[test]
    fn malformed_palette_values_keep_defaults() {
        let raw = bmp(90, 13, [1, 2, 3, 255]);
        let skin = parse_wsz_bytes(&wsz(&[
            ("numbers.bmp", &raw),
            (
                "pledit.txt",
                b"[Text]\nNormal=xxx\nCurrent=12345678\nNormalBG=\nSelectedBG=GGGGGG",
            ),
        ]))
        .unwrap();
        assert_eq!(skin.playlist_normal, 0xff00ff00);
        assert_eq!(skin.playlist_current, 0xffffffff);
        assert_eq!(skin.playlist_background, 0xff000000);
        assert_eq!(skin.playlist_selected_background, 0xff0000c6);
    }
    #[test]
    fn visualizer_palette_reads_all_slots_from_nested_case_insensitive_entry() {
        let raw = bmp(90, 13, [1, 2, 3, 255]);
        let palette = (0..24)
            .map(|i| format!("{i}, {}, {} ; color\r\n", i + 1, i + 2))
            .collect::<String>();
        let skin = parse_wsz_bytes(&wsz(&[
            ("numbers.bmp", &raw),
            ("Skin\\VISCOLOR.TXT", palette.as_bytes()),
        ]))
        .unwrap();
        assert_eq!(skin.visualizer_colors.len(), 24);
        for i in 0..24u32 {
            assert_eq!(
                skin.visualizer_colors[i as usize],
                0xff000000 | (i << 16) | ((i + 1) << 8) | (i + 2)
            );
        }
    }

    #[test]
    fn visualizer_malformed_and_missing_rows_keep_positional_defaults() {
        let mut skin = SkinData::new(HashMap::new());
        parse_visualizer_colors("\u{feff}1,2,3 // background\ninvalid\n\n256,0,0\n-1,2,3\n4 5 6 # spectrum\n7,8\n9,10,11,12", &mut skin);
        let mut expected = crate::assets::DEFAULT_VISUALIZER_COLORS.to_vec();
        expected[0] = 0xff010203;
        expected[5] = 0xff040506;
        assert_eq!(skin.visualizer_colors, expected);
    }

    #[test]
    fn visualizer_missing_file_uses_classic_defaults_and_root_entry_wins() {
        let raw = bmp(90, 13, [1, 2, 3, 255]);
        let skin = parse_wsz_bytes(&wsz(&[("numbers.bmp", &raw)])).unwrap();
        assert_eq!(
            skin.visualizer_colors,
            crate::assets::DEFAULT_VISUALIZER_COLORS
        );
        let skin = parse_wsz_bytes(&wsz(&[
            ("numbers.bmp", &raw),
            ("nested/viscolor.txt", b"1,2,3"),
            ("VISCOLOR.TXT", b"4,5,6"),
        ]))
        .unwrap();
        assert_eq!(skin.visualizer_colors[0], 0xff040506);
    }

    #[test]
    fn visualizer_text_is_bounded_and_extra_rows_are_ignored() {
        let raw = bmp(90, 13, [1, 2, 3, 255]);
        assert!(parse_wsz_bytes(&wsz(&[
            ("numbers.bmp", &raw),
            ("viscolor.txt", &vec![b'0'; 64 * 1024 + 1]),
        ]))
        .unwrap_err()
        .contains("65536-byte limit"));
        let mut skin = SkinData::new(HashMap::new());
        parse_visualizer_colors(&"1,2,3\n".repeat(25), &mut skin);
        assert_eq!(skin.visualizer_colors, vec![0xff010203; 24]);
    }

    #[test]
    fn generated_fallback_has_readable_digits_and_all_sprite_extents() {
        let b = SkinAsset::Numbers.fallback();
        for n in 0..10 {
            let foreground = (0..13)
                .flat_map(|y| (0..9).map(move |x| (y * 108 + n * 9 + x) * 4))
                .filter(|&i| b.rgba[i] == 166)
                .count();
            assert!(foreground > 0, "digit {n} needs foreground pixels");
        }
        for &slot in SkinAsset::all() {
            let b = slot.fallback();
            assert_eq!(b.rgba.len(), (b.width * b.height * 4) as usize);
            assert!(!b.rgba.chunks_exact(4).any(|c| c == [255, 0, 255, 255]));
        }
    }

    /// Optional local compatibility check; no skin packages are test fixtures or shipped assets.
    #[test]
    #[ignore = "requires user's sample/*.wsz files"]
    fn local_sample_compatibility() {
        let samples = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../sample");
        let mut count = 0;
        for entry in std::fs::read_dir(samples).unwrap() {
            let path = entry.unwrap().path();
            if path
                .extension()
                .is_some_and(|e| e.eq_ignore_ascii_case("wsz"))
            {
                let skin = load_skin(path.to_str().unwrap())
                    .unwrap_or_else(|e| panic!("{}: {e}", path.display()));
                assert!(skin.get(SkinAsset::MainBmp).width >= 275);
                println!("Loaded {}", path.file_name().unwrap().to_string_lossy());
                count += 1;
            }
        }
        assert!(count > 0);
    }
}
