# Story 05 – Local Library Management

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Partial — local queue implemented; library acceptance gaps remain
**Priority:** High  
**Depends on:** Story 04

---

## User Story
> As a user, I want to manage a library of local MP3/FLAC files in a playlist window so that I can browse, queue, and play tracks without opening files one-by-one.

---

## Verified state — 2026-09-19

**Implemented:** Recursive folder/file import, skin playlist, double-click play, drag reorder, previous/next and persisted queue/preferences are implemented.

**Remaining / scope:** Playlist height is fixed; durations are discovered when a track is loaded, not scanned for every entry. The 1000-files/5-seconds criterion is unmeasured. Titles use filenames; tagged metadata is not extracted. The planned Rust scan API was replaced by Dart directory enumeration.

**Evidence:** `lib/services/player_controller.dart` (`addFolder`, `_loadIndex`, `reorder`, `save`), `lib/ui/skin/skin_panels.dart`, `test/player_controller_test.dart`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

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
- [ ] 5.4: ClassicPlaylistPanel (fixed height; original variable-height target remains) (partial)
- [x] 5.5: Drag-and-drop reorder
- [x] 5.6: Previous/next navigation
- [x] 5.7: Persist/restore queue without startup autoplay
- [ ] 5.8: Populate duration for every imported track, before loading
- [ ] 5.9: Resizable playlist height
- [ ] 5.10: Benchmark 1000-file scan against 5-second target (validation pending)

---

## Definition of Done
User can add a music folder; tracks appear in the playlist window; double-click plays a track; Previous/Next navigate the list; playlist survives app restart.
