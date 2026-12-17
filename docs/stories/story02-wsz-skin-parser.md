# Story 02 – WSZ Skin Parser

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Partial — parser implemented; remaining acceptance checks pending
**Priority:** Critical  
**Depends on:** Story 01

---

## User Story
> As a developer, I need a Skin Parser that extracts .bmp files from a .wsz archive and maps them to named asset slots, so that the UI can render classic Winamp skins pixel-perfectly.

---

## Verified state — 2026-09-19

**Implemented:** Bounded WSZ decoding, generated sprite fallbacks, Flutter image cache/provider and parser tests exist; six local skins were inspected in Windows integration.

**Remaining / scope:** The original under-200-ms parser criterion has no recorded benchmark. Compatibility is limited by archive/image safety limits and tested fixtures, not every possible valid ZIP. The original missing-bitmap warning-log criterion is not evidenced.

**Evidence:** `native/skin_engine/src/parser.rs`, `native/skin_engine/src/fallback.rs`, `lib/services/skin_service.dart`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. Rust `skin_engine` crate can open any valid `.wsz` file (ZIP archive renamed to `.wsz`).
2. The following bitmaps are extracted and exposed by name: `main.bmp`, `cbuttons.bmp`, `titlebar.bmp`, `posbar.bmp`, `numbers.bmp`, `playpaus.bmp`, `shufrep.bmp`, `volume.bmp`, `balance.bmp`.
3. Each bitmap is decoded to raw RGBA bytes and made available via the Rust bridge as `Vec<u8>` with width/height metadata.
4. If a required bitmap is missing from the archive, a built-in default/fallback bitmap is used and a warning is logged.
5. Parsing a 500 KB .wsz file completes in under 200 ms on a mid-range PC.

---

## Technical Notes

### Rust crate: `skin_engine`
```
skin_engine/
└── src/
    ├── lib.rs
    ├── parser.rs    # ZIP extraction logic
    ├── assets.rs    # Asset slot enum + fallback map
    └── api.rs       # flutter_rust_bridge exposed functions
```

- Use `zip` crate for archive extraction.
- Use `image` crate for BMP → RGBA decoding.
- Asset slot enum:
  ```rust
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
  }
  ```

### Flutter Side
- Receive `Vec<u8>` + width/height → construct `dart:ui Image` using `decodeImageFromPixels`.
- Cache decoded images in a `SkinImageCache` singleton.
- Expose a `SkinProvider` InheritedWidget for downstream widgets.

### Implemented Winamp 2.x Coordinate Reference
The current geometry is in `lib/ui/skin/sprite_atlas.dart`; archive validation
and number-sheet alias handling are in `native/skin_engine/src/parser.rs`.
The historical 161×18 transport-sheet assumption was corrected during recovery.

- `main.bmp` — 275×116 px, full player background.
- `cbuttons.bmp` — separate 18-pixel-high normal/pressed rows; transport slots are 23 px wide, except Next at 22 px.
- `numbers.bmp` / `nums_ex.bmp` — 9×13 px digit glyphs; parser rules distinguish supported sheet variants.

---

## Tasks

- [x] 2.1: ZIP/image dependencies
- [x] 2.2: Bounded SkinAsset extraction
- [x] 2.3: Generated sprite fallback bitmaps
- [x] 2.4: Skin load bridge API
- [x] 2.5: Parser unit tests and local WSZ fixture coverage
- [x] 2.6: Flutter SkinProvider / SkinImageCache
- [ ] 2.7: Measure original 500 KB / under 200 ms parser target (validation pending)
- [ ] 2.8: Verify original missing-bitmap warning-log requirement (validation pending)

---

## Definition of Done
A `.wsz` file can be loaded at runtime; all 9 core bitmaps are available as Flutter `Image` objects; fallback works when a bitmap is absent.
