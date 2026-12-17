# Story 03 – Main Window Layout

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Partial — Windows and virtual Linux desktop checked
**Priority:** Critical  
**Depends on:** Story 01, Story 02

---

## User Story
> As a user, I want to load a .wsz skin file so that the player looks exactly like classic Winamp, with all controls positioned at their original pixel coordinates.

---

## Verified state — 2026-12-13

**Implemented:** Classic main/EQ/playlist windows, sprites, transport regions, marquee, shade and 1x/2x scale are implemented and tested on Windows.

**Linux:** The [virtual desktop test](../public-source.md#isolated-linux-test-from-a-git-checkout)
starts the release executable with Night Shift on Debian 12 amd64. Xvfb and
Openbox report 275 × 116 for the main and EQ windows, and 275 × 232 for the
playlist. All three move together. The test hides and reopens the playlist,
enables EQ and toggles the main window between heights 14 and 116.

**Remaining / scope:** Six-skin visual inspection is recorded. Exact
Winamp-reference comparison and physical Linux desktop validation remain open. The
original separate O/A/I/D/V clutter-control criterion is not implemented in
`ClassicMainPanel`; its current functional menu entry is **Player menu**.

**Evidence:** `lib/ui/skin/skin_panels.dart`, `lib/ui/skin/sprite_atlas.dart`, `lib/services/player_session.dart`, `integration_test/skin_validation_test.dart`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. The main window is exactly **275×116 logical pixels** (non-resizable by default).
2. The background renders the `main.bmp` from the loaded skin.
3. Title bar displays the app name and is draggable (moves the window).
4. The following regions are rendered as interactive widgets at correct Winamp 2.x coordinates:
   - Spectrum area (75×16 px at x:24, y:43); the initial placeholder was replaced by Story07
   - Time display (track position, MM:SS format) at x:26, y:26
   - Track title marquee at x:111, y:27
   - Original clutter bar target (O/A/I/D/V at y:22); the recovered panel does not expose these as separate functional controls
5. Clicking any non-functional area does not crash the app.
6. The window renders correctly on Windows and Linux desktop.

---

## Technical Notes

### Flutter Layout Strategy
Use a `Stack` widget with `Positioned` children — no flex layout. All coordinates are hardcoded constants derived from the Winamp 2.x specification.

The example below is the original scaffold. Current runtime hit/draw geometry
is defined in `ClassicMainPanel` / `ClassicSprites` in `skin_panels.dart` and
`sprite_atlas.dart`; `skin_constants.dart` is not used by the recovered panel.

```dart
// lib/ui/skin/skin_constants.dart
class WinampCoords {
  static const mainWindowSize = Size(275, 116);
  static const timeDisplayRect = Rect.fromLTWH(26, 26, 65, 13);
  static const titleMarqueeRect = Rect.fromLTWH(111, 27, 153, 10);
  static const spectrumRect    = Rect.fromLTWH(24, 43, 75, 16);
  // ... etc.
}
```

### Window Chrome
- Use `window_manager` Flutter package to remove native chrome and set fixed size.
- Implement custom drag-to-move on the title bar region.

### Pixel Scaling
- Use `MediaQuery.devicePixelRatio` to scale the 275×116 canvas correctly on high-DPI displays.
- Wrap the entire window in a `Transform.scale` widget.

### Component Breakdown
```
MainWindow (275×116 Stack)
├── SkinBackground (main.bmp)
├── TitleBar (draggable region, close/minimize buttons)
├── TimeDisplay (digit sprites from numbers.bmp)
├── TrackTitleMarquee (scrolling text)
├── SpectrumAnalyzer (implemented in Story 07)
├── ControlButtons (Story 04)
├── VolumeBar (Story 04)
└── PositionBar (Story 04)
```

---

## Tasks

- [x] 3.1: Fixed logical window dimensions via window_manager
- [x] 3.2: Classic coordinates and sprite atlas
- [x] 3.3: ClassicMainPanel Stack layout in MainWindowPage
- [x] 3.4: Skin background painting
- [x] 3.5: Window drag and close controls
- [x] 3.6: Sprite digit time display
- [x] 3.7: Track title marquee
- [ ] 3.8: Exact Winamp reference comparison (validation pending)
- [ ] 3.9: Linux desktop rendering validation (virtual X11 passed, physical desktop pending)

---

## Definition of Done
The main window renders at 275×116 px with the correct skin background; title bar is draggable; time display and marquee are visible; layout matches Winamp 2.x screenshot references.
