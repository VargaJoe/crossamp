# Classic workflow and Winamp compatibility

Joe's October 3 feedback expands the remote playback milestone to playlist
document interoperability and classic desktop usability. All changes run in the
canonical checkout and retain one Rust audio owner and one Flutter queue owner.

## Playlist interaction

Click focuses/selects a row; Up/Down, Home/End and Page Up/Down move the selection
and scroll it into view. Shift extends a range, Ctrl-click toggles individual
rows, Ctrl+A selects all, and Enter plays the focused entry. Delete or **REM →
Remove selected** removes the whole selection in one queue transaction; source
files remain on disk. **SEL** offers all/none/invert. Selection follows stable
occurrence IDs through reordering and conservative reconciliation after removal.
The batch command validates rendered IDs so a stale click cannot delete a newer
row. Keeping the currently playing entry preserves its playback and position.

The bottom-right grip resizes the playlist in both directions, with a 275×116
logical minimum. Dimensions persist and respect 1x/2x scaling; a shaded playlist
keeps its chosen width. Main and EQ preserve the classic fixed layout with 1x/2x
scaling, rather than distorting bitmap controls.

**Open → Open playlist** and **LIST OPT → Load playlist** read M3U, Unicode M3U8
and PLS v2. All three addition policies apply. **LIST OPT → Save playlist** offers
format selection; Unicode M3U8 is preferred for portable accented names. See
[format rules, encoding limits and fixtures](playlist-formats.md). Parsing fails
before queue mutation. Missing audio files can stay as portable playlist entries;
a subsequent decoder/network failure is recoverable and leaves the imported
queue available for Next. Imported repeated songs get separate runtime IDs, which
unwrap to the actual local or remote locator in the decoder. Export never writes
internal IDs. Explicit imported titles survive playback and subsequent export.

## Messages and native windows

Errors show a short **Hiba · részletek** action plus a close button. The banner
expires after 12 seconds; an unchanged native error cannot reappear on every
poll. **Player menu → Last error details** retains the latest error for the
session, without writing diagnostics into preferences. Details use selectable,
scrollable text in a temporary 560×360 window; original geometry and windowshade
are restored. Auxiliary windows are temporarily hidden so their owned z-order
cannot cover a dialog, and their requested visibility is restored afterward.
Pending playlist resize persistence is suppressed during temporary dialogs.
The live transition notice is similarly readable through its details action.

Windows auxiliary HWNDs have the main HWND as owner. Windows can raise/restore
them as one application group, and a main-focus callback refreshes visible owned
windows without moving them or making them globally always-on-top. Main minimize
still hides the panels and restore respects EQ/playlist visibility preferences.

## Audio controls and input information

The green **Balance** slider controls left/right attenuation in the real stereo
DSP path, after mixing. Center preserves both channels; -1 mutes right, +1 mutes
left; double-click restores center. It persists and survives EQ, seeks and source
changes. Local, HTTP, ICY and HLS all share the same processing path.

Mono/stereo are input indicators, not switches. kHz reports the source's sampling
rate; kbps reports known source bitrate. Unknown values stay unknown. Symphonia
provides local input sample rate/channels; PCM bitrate uses coded sample width.
Compressed local kbps is an encoded-file average including container/tag bytes.
Remote fields come from FFmpeg's selected **input** audio stream, never its
normalized 48 kHz stereo output. No second network probe is needed. Bounded stderr
parsing discards raw lines and prevents an obsolete seek decoder from overwriting
current telemetry. More than two input channels do not light a false stereo lamp.

Classic skin numeric slots are only three glyphs for bitrate and two for kHz
([reference geometry](https://github.com/captbaritone/webamp/blob/master/packages/webamp/css/main-window.css)).
The panel displays integer kHz (44 for 44.1 kHz); the full original value stays in
its tooltip and accessibility text. Values beyond those slots display `++` kHz
or `+++` kbps instead of silently clipping to another number. Numeric widgets
preserve MAIN.BMP's neighboring unit labels at both 1x and 2x scale.

## Winamp research and next features

The original Classic main/EQ used fixed size or double size; playlist/video/library
windows could be resized at the bottom-right. This matches the implemented size
policy. [Winamp support forum](https://forums.winamp.com/forum/winamp/winamp-technical-support/227242-the-size-of-winamp).

Winamp's help documents balance, playlist selection, M3U/M3U8/PLS saves, global
hotkeys, ReplayGain, library/history/bookmarks, tagging, podcasts, CD functions
and visualization presets. [Official desktop help](https://support.winamp.com/winamp-desktop-player-for-windows).

The community visualizations Joe remembers include **AVS** and **MilkDrop**.
MilkDrop uses editable presets; the author's original implementation/source is
documented at [Geisswerks](https://www.geisswerks.com/about_milkdrop.html).
[AVS upstream](https://github.com/grandchild/vis_avs) distinguishes its rendering
library from its Winamp plugin frontend. WSZ skin loading does not imply native
Winamp DLL plugin support. A future cross-platform MilkDrop investigation should
start with [projectM](https://github.com/projectM-visualizer/projectm), whose
library accepts host-provided PCM and renders compatible presets. GPU embedding,
licensing, performance and actual preset compatibility need a separate proof.

Recommended next slices, based on CrossAmp's current gaps:

| Priority | Feature | Why it helps |
|---|---|---|
| 1 | Jump/search in playlist, drag/drop imports | Fast navigation through large mixed queues |
| 1 | ReplayGain and limiter policy | Consistent loudness between tracks and stations |
| 1 | Global/media-key controls, output device selection | Everyday desktop use outside the foreground app |
| 2 | Stream now-playing metadata and station bookmarks/history | Identify and revisit radio sources |
| 2 | Detailed file information, tag editing, sorting | Better organization without a full library database |
| 2 | Dedicated visualization window with projectM presets | Community visuals while retaining the same audio owner |
| 3 | Media library/smart views, podcasts, modern skins | Larger independently scoped features |
| 3 | Video, CD rip/burn, transcoding and device sync | Legacy parity only if Joe needs it |

Account-based services and untrusted Winamp DLL loading are not implemented by
this slice. Native Winamp itself is not used as an automated oracle: fixture
format/encoding and CrossAmp roundtrip/decode are tested, with a real Winamp
roundtrip left in the manual checklist.

## Verification and manual smoke

Final validation on 2026-10-03: **190 Flutter tests passed**, analysis found no
issues, and the Rust workspace passed **112 tests** (96 audio, 15 skin, 1 AI;
18 opt-in tests ignored in the ordinary run). The fixture runner separately
passed **12 HTTP + 12 certificate-verified HTTPS tests**, including actual PCM
balance and 8 kHz mono input telemetry through a 48 kHz stereo output path.
Rust formatting passed. Clippy passed with the repository's existing bridge,
style and test lint categories allowed; an unfiltered `-D warnings` baseline
is not clean.

The Windows Release AOT/device smoke passed actual local/remote playback, finite
seek (3220 ms), live controls, failure navigation, all three addition policies,
duplicate playlist occurrences, batch deletion and native source information.
Stalled Stop measured 0 ms at millisecond resolution. It verified a 420×320
playlist and both owned panels hidden during a dialog, including an EQ engine
created as the dialog opened, then both restored. The runner rebuilds the ordinary
Release app afterward and resets only its dedicated test preferences on each run.
Strict diff review, changed-source secret-pattern checks, documentation links and
PowerShell syntax passed. Physical listening, real Alt+Tab and an actual Winamp
application roundtrip remain Joe's manual acceptance checks.

Source-display correction on 2026-10-04: **192 Flutter tests passed**, analysis
remained clean and the normal Windows Release build passed. New rendered-pixel
regressions preserve both unit labels at 1x/2x for unknown, 44.1/48/96/192 kHz
and bitrate overflow; accessibility retains exact values, including 44.101 kHz.
The ordinary application was reopened and its unit labels visually checked.

```powershell
flutter test --no-pub
flutter analyze --no-pub
cargo test --locked --manifest-path native/Cargo.toml --workspace
cargo clippy --locked --manifest-path native/Cargo.toml --workspace --all-targets
.\tests\run-remote-tests.ps1 -Port 18835
# In another terminal for the AOT/device smoke:
python tests/remote_fixture_server.py --ffmpeg vendor/ffmpeg/ffmpeg.exe --port 18785
.\tests\run-remote-release-smoke.ps1 -FixtureUrl http://127.0.0.1:18785
```

The strict native lint run uses the established baseline allowances:

```powershell
cargo clippy --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp --all-targets -- -A unexpected_cfgs -A clippy::empty_line_after_doc_comments -A clippy::iter_skip_next -A clippy::manual_is_multiple_of -A clippy::field_reassign_with_default -A clippy::assertions_on_constants -D warnings
```

Joe: add three songs; click a row, use arrows/Shift/Ctrl+A, then Delete; verify
only selected rows disappear. Resize playlist from its corner, shade/unshade,
restart and verify size. Switch to another application and back; EQ/playlist
should return together. Try a bad URL: open full error details, close or wait
12 seconds, then inspect Last error details. Move balance while listening to
stereo headphones and double-click center; check source indicators on mono and
stereo tracks. Save M3U8/PLS, load into Winamp, save there and reload into CrossAmp;
include accented titles, a relative path, a live URL and a repeated song.
