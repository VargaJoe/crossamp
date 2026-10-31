# Story 05 – Local Library Management

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Done — Windows
**Priority:** High  
**Depends on:** Story 04

---

## User Story
> As a user, I want to manage a library of local MP3/FLAC files in a playlist window so that I can browse, queue, and play tracks without opening files one-by-one.

---

## Verified state — 2026-09-26

The later unreleased [Media library milestone](../media-library.md) provides the
separate searchable Windows/Android collection, retained root index, favorites
and saved playlists. The dated Windows queue/import evidence below keeps its
original scope and performance measurement.

**Implemented:** Recursive folder/file import, skin playlist, double-click play, drag reorder, previous/next, persisted queue/preferences and a vertically resizable playlist window are implemented. The playlist keeps its 275-pixel logical width, enforces the documented 116-pixel minimum height, and restores the chosen logical height at both 1x and 2x skin scale. A native batch probe reads title, artist, album and duration before rows are displayed; missing tags fall back to the filename and one bad file does not discard other results.

**Validation:** The Windows Release smoke imported 1000 distinct WAV files through the complete `addFolder` path in 389 ms, below the 5-second criterion. It also verified a 275×348 native playlist window and pre-load duration extraction. The opt-in optimized Rust probe gate processed 1000 distinct files in a 1.10-second test run. Other platforms remain unvalidated.

**Evidence:** `native/audio_engine/src/metadata.rs`, `lib/services/player_controller.dart` (`addFolder`, `addFiles`, `reorder`, `save`), `lib/ui/skin/skin_panels.dart`, `test/player_controller_test.dart`, and `tool/release_smoke.dart`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. User can add a **folder** or individual **files** to the library via a dialog.
2. All audio files under a selected folder (recursive) are scanned and added to the playlist.
3. The **Playlist Window** (Winamp classic style, 275× variable height) displays:
   - Track number, title (from ID3 or filename), duration.
4. Double-clicking a playlist entry loads and plays that track.
5. Track order in the playlist can be changed via drag-and-drop.
6. **Previous / Next** transport buttons move through the playlist.
7. Library/playlist is persisted across app restarts (saved to local storage).
8. Scanning a folder of 1000 files completes within 5 seconds.

---

## Technical Notes

### Rust Side
- `audio_engine` crate provides a `scan_folder(path: String) -> Vec<TrackInfo>` function.
- `TrackInfo` struct:
  ```rust
  pub struct TrackInfo {
      pub path: String,
      pub title: Option<String>,
      pub artist: Option<String>,
      pub album: Option<String>,
      pub duration_ms: u64,
  }
  ```
- Use `walkdir` crate for recursive directory traversal.
- ID3/metadata reading via `symphonia` probe (already a dependency from Story 04).

### Flutter Side
- `LibraryService` manages an in-memory playlist (`List<TrackInfo>`).
- Persist playlist as JSON in the app's documents directory using `path_provider`.
- `PlaylistWindow` widget: a separate resizable overlay window (use `window_manager` multi-window or an overlay within the main window stack).
- Playlist scrollable list: `ReorderableListView` for drag-and-drop reordering.

### Playlist Window Layout (Winamp style)
- Fixed width: 275 px, minimum height: 116 px, user-resizable vertically.
- Background: dark (`#000000` or skin-defined color).
- Row height: 13 px (matches Winamp playlist font size).
- Currently playing track is highlighted.

---

## Tasks

- [x] 5.1: Original Rust walkdir scanner replaced by Dart addFolder (superseded; no duplicate implementation required)
- [x] 5.2: Original scan_folder bridge not needed by current design (superseded; no duplicate implementation required)
- [x] 5.3: PlayerController recursive folder import and persistence
- [x] 5.4: ClassicPlaylistPanel with variable-height list viewport
- [x] 5.5: Drag-and-drop reorder
- [x] 5.6: Previous/next navigation
- [x] 5.7: Persist/restore queue without startup autoplay
- [x] 5.8: Populate duration and tag metadata for every imported track, before loading
- [x] 5.9: Resizable playlist height (fixed 275 px width, 116 px minimum, persisted logical height)
- [x] 5.10: Benchmark 1000-file scan against 5-second target (389 ms Windows Release smoke)

---

## Definition of Done
User can add a music folder; tracks appear in the playlist window; double-click plays a track; Previous/Next navigate the list; playlist survives app restart.
