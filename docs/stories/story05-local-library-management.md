# Story 05 – Local Library Management

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Not started  
**Priority:** High  
**Depends on:** Story 04

---

## User Story
> As a user, I want to manage a library of local MP3/FLAC files in a playlist window so that I can browse, queue, and play tracks without opening files one-by-one.

---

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
- [ ] Rust: add `walkdir` crate, implement `scan_folder`
- [ ] Rust: expose `scan_folder` via bridge API
- [ ] Flutter: implement `LibraryService` with folder-add and persistence
- [ ] Flutter: implement `PlaylistWindow` widget
- [ ] Flutter: implement drag-and-drop reordering
- [ ] Wire Previous/Next buttons to playlist navigation
- [ ] Persist and restore playlist on startup

---

## Definition of Done
User can add a music folder; tracks appear in the playlist window; double-click plays a track; Previous/Next navigate the list; playlist survives app restart.
