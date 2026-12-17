// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Original procedural fallback artwork. No third-party skin assets are bundled.
use crate::assets::{SkinAsset, SkinBitmap};
const INK: [u8; 4] = [166, 225, 150, 255];
const DARK: [u8; 4] = [15, 20, 19, 255];
const LIGHT: [u8; 4] = [115, 123, 137, 255];

fn rect(b: &mut SkinBitmap, x: u32, y: u32, w: u32, h: u32, c: [u8; 4]) {
    for py in y..(y + h).min(b.height) {
        for px in x..(x + w).min(b.width) {
            let i = ((py * b.width + px) * 4) as usize;
            b.rgba[i..i + 4].copy_from_slice(&c);
        }
    }
}
fn button(b: &mut SkinBitmap, x: u32, y: u32, w: u32, h: u32) {
    rect(b, x, y, w, h, LIGHT);
    rect(b, x + 1, y + 1, w - 2, h - 2, [54, 59, 69, 255]);
    rect(b, x + 1, y + h - 1, w - 1, 1, DARK);
}
fn glyph(ch: char) -> [u8; 5] {
    match ch.to_ascii_uppercase() {
        '0' => [7, 5, 5, 5, 7],
        '1' => [2, 6, 2, 2, 7],
        '2' => [7, 1, 7, 4, 7],
        '3' => [7, 1, 7, 1, 7],
        '4' => [5, 5, 7, 1, 1],
        '5' => [7, 4, 7, 1, 7],
        '6' => [7, 4, 7, 5, 7],
        '7' => [7, 1, 1, 1, 1],
        '8' => [7, 5, 7, 5, 7],
        '9' => [7, 5, 7, 1, 7],
        'A' => [2, 5, 7, 5, 5],
        'B' => [6, 5, 6, 5, 6],
        'C' => [7, 4, 4, 4, 7],
        'D' => [6, 5, 5, 5, 6],
        'E' => [7, 4, 6, 4, 7],
        'F' => [7, 4, 6, 4, 4],
        'G' => [7, 4, 5, 5, 7],
        'H' => [5, 5, 7, 5, 5],
        'I' => [7, 2, 2, 2, 7],
        'J' => [1, 1, 1, 5, 7],
        'K' => [5, 5, 6, 5, 5],
        'L' => [4, 4, 4, 4, 7],
        'M' => [5, 7, 7, 5, 5],
        'N' => [5, 7, 7, 7, 5],
        'O' => [7, 5, 5, 5, 7],
        'P' => [7, 5, 7, 4, 4],
        'Q' => [7, 5, 5, 7, 1],
        'R' => [6, 5, 6, 5, 5],
        'S' => [7, 4, 7, 1, 7],
        'T' => [7, 2, 2, 2, 2],
        'U' => [5, 5, 5, 5, 7],
        'V' => [5, 5, 5, 5, 2],
        'W' => [5, 5, 7, 7, 5],
        'X' => [5, 5, 2, 5, 5],
        'Y' => [5, 5, 2, 2, 2],
        'Z' => [7, 1, 2, 4, 7],
        '-' => [0, 0, 7, 0, 0],
        ':' => [0, 2, 0, 2, 0],
        '.' => [0, 0, 0, 0, 2],
        '+' => [0, 2, 7, 2, 0],
        _ => [0; 5],
    }
}
fn label(b: &mut SkinBitmap, x: u32, y: u32, s: &str, scale: u32) {
    for (i, ch) in s.chars().enumerate() {
        for (row, bits) in glyph(ch).iter().enumerate() {
            for col in 0..3 {
                if bits & (4 >> col) != 0 {
                    rect(
                        b,
                        x + i as u32 * 4 * scale + col * scale,
                        y + row as u32 * scale,
                        scale,
                        scale,
                        INK,
                    );
                }
            }
        }
    }
}
pub fn generate(slot: SkinAsset) -> SkinBitmap {
    let (w, h) = slot.expected_size();
    let mut b = SkinBitmap::solid(w, h, [36, 39, 46, 255]);
    match slot {
        SkinAsset::MainBmp | SkinAsset::EqMain => {
            button(&mut b, 0, 0, 275, 116);
            rect(&mut b, 12, 23, 251, 52, DARK);
            if slot == SkinAsset::EqMain {
                label(&mut b, 95, 4, "EQUALIZER", 1);
                for x in [0, 69, 128, 187] {
                    button(&mut b, x + 10, 119, 26, 12);
                    label(&mut b, x + 15, 122, "ON", 1);
                }
                for y in [134, 149] {
                    button(&mut b, 0, y, 275, 14);
                    label(&mut b, 95, y + 4, "EQUALIZER", 1);
                }
                for y in [164, 176] {
                    button(&mut b, 0, y, 11, 11);
                    button(&mut b, 224, y, 44, 12);
                    label(&mut b, 228, y + 3, "PRESETS", 1);
                }
                for y in 164..293 {
                    rect(&mut b, 13, y, 209, 1, DARK);
                }
            } else {
                label(&mut b, 95, 4, "CROSSAMP", 1);
            }
        }
        SkinAsset::Numbers => {
            rect(&mut b, 0, 0, w, h, DARK);
            for n in 0..10 {
                label(&mut b, n * 9 + 1, 1, &n.to_string(), 2);
            }
            label(&mut b, 100, 1, "-", 2);
        }
        SkinAsset::CButtons => {
            for y in [0, 18] {
                for x in [0, 23, 46, 69, 92] {
                    button(&mut b, x, y, 23, 18);
                }
                rect(&mut b, 7, y + 5, 2, 8, INK);
                rect(&mut b, 12, y + 5, 2, 8, INK);
                for i in 0..7 {
                    rect(&mut b, 31 + i, y + 5 + i / 2, 1, 7 - i, INK);
                }
                rect(&mut b, 53, y + 5, 3, 8, INK);
                rect(&mut b, 59, y + 5, 3, 8, INK);
                rect(&mut b, 77, y + 5, 8, 8, INK);
                rect(&mut b, 100, y + 5, 2, 8, INK);
                rect(&mut b, 105, y + 5, 2, 8, INK);
            }
            for y in [0, 16] {
                button(&mut b, 114, y, 22, 16);
                label(&mut b, 123, y + 5, "+", 1);
            }
        }
        SkinAsset::TitleBar => {
            for y in [0, 15, 29, 42, 57, 72] {
                button(&mut b, 27, y, 275, 14);
                label(&mut b, 120, y + 4, "CROSSAMP", 1);
            }
            for y in [0, 9, 18, 27] {
                for x in [0, 9, 18] {
                    button(&mut b, x, y, 9, 9);
                }
            }
            label(&mut b, 21, 2, "X", 1);
            label(&mut b, 12, 2, "-", 1);
        }
        SkinAsset::PosBar => {
            rect(&mut b, 0, 0, 248, 10, DARK);
            rect(&mut b, 0, 4, 248, 2, LIGHT);
            button(&mut b, 248, 0, 29, 10);
            button(&mut b, 278, 0, 29, 10);
        }
        SkinAsset::Volume | SkinAsset::Balance => {
            for frame in 0..28 {
                rect(&mut b, 0, frame * 15, w, 15, DARK);
                rect(
                    &mut b,
                    if slot == SkinAsset::Balance { 9 } else { 0 },
                    frame * 15 + 6,
                    if slot == SkinAsset::Balance { 38 } else { 68 },
                    2,
                    LIGHT,
                );
            }
            button(&mut b, 0, 422, 14, 11);
            button(&mut b, 15, 422, 14, 11);
        }
        SkinAsset::ShufRep => {
            for y in [0, 15, 30, 45] {
                button(&mut b, 0, y, 28, 15);
                label(&mut b, 3, y + 5, "REP", 1);
                button(&mut b, 28, y, 47, 15);
                label(&mut b, 33, y + 5, "SHUFFLE", 1);
            }
            for y in [61, 73] {
                for x in [0, 46] {
                    button(&mut b, x, y, 23, 12);
                    label(&mut b, x + 7, y + 4, "EQ", 1);
                    button(&mut b, x + 23, y, 23, 12);
                    label(&mut b, x + 30, y + 4, "PL", 1);
                }
            }
        }
        SkinAsset::PlayPaus => {
            rect(&mut b, 0, 0, w, h, DARK);
            for i in 0..6 {
                rect(&mut b, 1 + i, 1 + i / 2, 1, 7 - i, INK);
            }
            rect(&mut b, 10, 1, 2, 7, INK);
            rect(&mut b, 14, 1, 2, 7, INK);
            rect(&mut b, 19, 1, 7, 7, INK);
        }
        SkinAsset::Monoster => {
            for y in [0, 12] {
                label(&mut b, 1, y + 3, "STEREO", 1);
                label(&mut b, 30, y + 3, "MONO", 1);
            }
        }
        SkinAsset::Pledit => {
            for y in [0, 21] {
                button(&mut b, 0, y, 178, 20);
                label(&mut b, 47, y + 7, "PLAYLIST", 1);
            }
            button(&mut b, 0, 42, 12, 29);
            button(&mut b, 31, 42, 20, 29);
            button(&mut b, 0, 72, 125, 38);
            button(&mut b, 126, 72, 150, 38);
            button(&mut b, 179, 0, 25, 38);
            label(&mut b, 10, 88, "ADD  DEL  SEL", 1);
            label(&mut b, 140, 88, "LIST", 1);
            button(&mut b, 52, 53, 8, 18);
            button(&mut b, 61, 53, 8, 18);
        }
        SkinAsset::Text => {
            rect(&mut b, 0, 0, w, h, DARK);
            for (row, chars) in ["ABCDEFGHIJKLMNOPQRSTUVWXYZ", "0123456789 .:()-'!_+"]
                .iter()
                .enumerate()
            {
                for (i, ch) in chars.chars().enumerate() {
                    label(&mut b, i as u32 * 5, row as u32 * 6, &ch.to_string(), 1);
                }
            }
        }
    }
    b
}
