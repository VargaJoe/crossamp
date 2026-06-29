# Story 02 – WSZ Skin Parser

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Not started  
**Priority:** Critical  
**Depends on:** Story 01

---

## User Story
> As a developer, I need a Skin Parser that extracts .bmp files from a .wsz archive and maps them to named asset slots, so that the UI can render classic Winamp skins pixel-perfectly.

---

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

### Winamp 2.x Coordinate Reference
The canonical sprite sheet layout is documented in the [Winamp Skin Archive](https://skins.webamp.org). Key reference:
- `main.bmp` — 275×116 px, full player background.
- `cbuttons.bmp` — 161×18 px, transport button sprites (prev/play/pause/stop/next).
- `numbers.bmp` — 99×13 px, digit sprites 0–9 + colon.

---

## Tasks
- [ ] Add `zip` and `image` crates to `skin_engine/Cargo.toml`
- [ ] Implement `SkinAsset` enum and ZIP extraction in `parser.rs`
- [ ] Implement fallback bitmap generation (solid-color placeholder)
- [ ] Expose `load_skin(path: String) -> SkinData` via bridge API
- [ ] Write unit tests for extraction (test with a known `.wsz` fixture)
- [ ] Flutter: implement `SkinProvider` + `SkinImageCache`

---

## Definition of Done
A `.wsz` file can be loaded at runtime; all 9 core bitmaps are available as Flutter `Image` objects; fallback works when a bitmap is absent.
