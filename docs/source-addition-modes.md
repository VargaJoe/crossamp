# Source addition modes

The menu names, Ctrl+O and shaded-window behavior below describe Windows.
Android uses system document/tree pickers for local imports and the same URL
dialog/add modes for the new [A0 streaming implementation](android-streaming.md).
Frozen candidates keep their earlier scope; dated device qualification is in
[phone proof](android-phone-proof.md) and [release readiness](release-readiness.md).

Every user action that adds local files, a folder or a stream first asks how to
change the playback queue. The Open control, player menu, Ctrl+O and playlist ADD
actions use the same choices:

| Choice | Queue | Playback |
| --- | --- | --- |
| **Sor cseréje és lejátszás** | Replace the previous queue with the selected source(s) | Start the first imported item |
| **Hozzáfűzés és lejátszás** | Append to the existing queue | Start the first newly imported item |
| **Hozzáfűzés, állapot megtartása** | Append to the existing queue | Keep the current item, position and playing/paused/stopped state |

Keeping state also applies to an empty queue: adding its first item does not
start playback. Folder replacement and append-and-play start the first supported
file in sorted recursive path order. File selection retains picker order.

The Windows choice is a native menu and works in the full and shaded player. The
Flutter fallback uses a compact dialog that fits the 275×116 player; a shaded
window expands while the dialog is open and restores its shade after selection
or cancellation. The stream URL/type dialog follows the mode choice.

Cancelling either choice or the file/folder/URL picker submits no queue change.
An empty or unreadable folder, unsupported/missing files, or a failed local
metadata probe cannot clear the old queue in replacement mode. A mixed local
replacement containing a failed probe is rejected as a whole. The controller
publishes the validated replacement once, rather than clearing before import.

Existing source identities remain unique. Append skips local paths already in
the queue. Adding an existing remote URL keeps its existing row; append-and-play
selects that row, while keep-state leaves playback alone. Replacement accepts a
source already present in the old queue and removes the other rows. A valid URL
that fails during network playback remains in the requested replacement queue
and reports the normal recoverable playback error.

## Implementation and checks

`SourceAddMode` is in `lib/services/player_controller.dart`. The public source
methods accept `mode`; the existing internal `autoplay` arguments remain
compatible. `PlayerSession` routes the explicit `addMode` name to the main audio
owner, including calls from auxiliary windows. The Flutter callback/dialog lives
in `lib/ui/main_window.dart`. Native decoding and output ownership are unchanged.

The controller matrix in `test/source_add_mode_test.dart` covers files, recursive
folders, finite HTTP media and live sources in all three modes from playing,
paused, stopped and empty states. It also covers failed queue publication,
delayed/failed/per-item metadata probing, invalid imports and replacement of
existing sources. `test/source_add_mode_ui_test.dart` covers native menu choices,
picker cancellation, auxiliary routing, compact layout and shade restoration.
The real Windows AOT smoke in `tool/remote_smoke.dart` exercises state preservation
through the native queue, folder import while live HLS is paused, append-and-play,
replacement and appending to an empty queue.

Validation on 2026-10-03: all 148 Flutter tests passed, including 74 controller
addition-policy regressions and five UI/dispatch tests. Flutter analysis found no
issues. The Rust workspace passed 103 tests (the existing 16 opt-in tests remain
separate). The Windows Release AOT/device smoke passed the three addition modes
and state preservation through the native queue; the ordinary Release build was
restored successfully. The source-chooser entry was inspected in a real Windows
window; automated mode selection is covered at the menu channel and Flutter UI
layers. Strict diff review caught and fixed the per-item probe-error case above.

## Manual smoke

1. Start a local track. Add another file with **Hozzáfűzés, állapot megtartása**:
   the original should continue at its current position and the new row appear
   at the end. Repeat while paused and stopped; neither should start playing.
2. Choose **Hozzáfűzés és lejátszás** with a new file or stream: retain old rows
   and start the new item. Repeat with a folder; its first imported item starts.
3. Choose **Sor cseréje és lejátszás**: retain only the newly selected source(s)
   and start their first item. Selecting the currently playing file also works.
4. Repeat keep-state on an empty queue: Play must be pressed to start the item.
5. Cancel the mode/picker, or choose an empty folder in replacement mode: retain
   the old queue. Try Open, Ctrl+O, the player menu and playlist ADD, in full and
   shaded views.

The HTTP/ICY/HLS URLs and reproducible fixture server are documented in
[remote media sources](remote-media-sources.md).

Winamp playlist document import now offers the same three modes. Documents preserve repeated entries via unique runtime occurrence IDs; direct file/folder/URL additions retain source deduplication. See [classic workflow](classic-workflow.md) and [playlist formats](playlist-formats.md).
