# Story 03 – Main Window Layout

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Not started  
**Priority:** Critical  
**Depends on:** Story 01, Story 02

---

## User Story
> As a user, I want to load a .wsz skin file so that the player looks exactly like classic Winamp, with all controls positioned at their original pixel coordinates.

---

## Acceptance Criteria
1. The main window is exactly **275×116 logical pixels** (non-resizable by default).
2. The background renders the `main.bmp` from the loaded skin.
3. Title bar displays the app name and is draggable (moves the window).
4. The following regions are rendered as interactive widgets at correct Winamp 2.x coordinates:
   - Spectrum analyzer placeholder (75×16 px at x:24, y:43)
   - Time display (track position, MM:SS format) at x:26, y:26
   - Track title marquee at x:111, y:27
   - Clutter bar buttons (O/A/I/D/V) at y:22
5. Clicking any non-functional area does not crash the app.
6. The window renders correctly on Windows and Linux desktop.

---

## Technical Notes

### Flutter Layout Strategy
Use a `Stack` widget with `Positioned` children — no flex layout. All coordinates are hardcoded constants derived from the Winamp 2.x specification.

```dart
// lib/ui/skin/skin_constants.dart
class WinampCoords {
  static const mainWindowSize = Size(275, 116);
  static const timeDisplayRect = Rect.fromLTWH(26, 26, 65, 13);
  static const titleMarqueeRect = Rect.fromLTWH(111, 27, 153, 10);
  static const spectrumRect    = Rect.fromLTWH(24, 43, 76, 16);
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
├── SpectrumPlaceholder (grey box for now)
├── ControlButtons (Story 04)
├── VolumeBar (Story 04)
└── PositionBar (Story 04)
```

---

## Tasks
- [ ] Add `window_manager` dependency and configure fixed window size
- [ ] Create `WinampCoords` constants file
- [ ] Implement `MainWindow` widget with `Stack` layout
- [ ] Implement `SkinBackground` widget (renders `main.bmp`)
- [ ] Implement `TitleBar` with drag-to-move and close button
- [ ] Implement `TimeDisplay` using digit sprites
- [ ] Implement `TrackTitleMarquee` (auto-scrolling)
- [ ] Verify pixel accuracy against Winamp 2.x screenshot references

---

## Definition of Done
The main window renders at 275×116 px with the correct skin background; title bar is draggable; time display and marquee are visible; layout matches Winamp 2.x screenshot references.
