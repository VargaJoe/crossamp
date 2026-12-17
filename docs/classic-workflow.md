# Classic workflow and Winamp compatibility

The remote playback follow-up adds playlist document interoperability and
classic desktop usability. All changes run in the
canonical checkout and retain one Rust audio owner and one Flutter queue owner.

Android reuses these original panel widgets with uniform composition and focused
skin zoom. Its SAF playlist handling and physical touch gates are documented in
the [Android handoff](android-phone-proof.md); desktop evidence does not qualify
phone behavior.

## CrossAmp default appearance and EQ controls

The default main, EQ and playlist panels use the website's graphite surfaces,
signal green, rounded outlined controls and system typography. The main panel
has a distinct green Play button, an apps menu icon and the approved Signal gate
mark at the bottom right. Shared colors live in `lib/ui/crossamp_theme.dart`;
the canonical palette and artwork remain in `assets/branding/brand-guide.md`.
Imported WSZ artwork keeps its own palette and logos.
Default marquee overflow uses the rendered system-font width; imported TEXT.BMP
titles retain their fixed five-pixel glyphs. Repeated titles keep a 25-pixel gap.
Imported timer/source overlays retain their existing background color.

EQ **ON** only enables/disables the equalizer. The right-hand **PRESETS** button
opens named presets, Save/Delete and **Flat** (reset). The left-hand **AUTO**
button is disabled with an explanatory tooltip. Automatic per-track preset
assignment/loading is future work; it must not open the preset menu or imply
automatic behavior that the player does not implement.

Imported playlists align their shade/close targets with the expanded header's
art at y=5, and the shaded header at y=3. PLEDIT embeds a second transport/time
display in the footer bitmap; CrossAmp omits this nonfunctional strip by tiling
the skin's own footer extension area. List Ops, track count and the resize
corner remain. Original WSZ files are not modified.

2026-10-27 local validation: `flutter test --no-pub --concurrency=1` passed 452
tests, including coordinate and sprite checks at 1x/2x and 275/425-pixel widths.
A parallel run exposed the unchanged visualization service test's real-timer
race during automatic shuffle; its isolated rerun passed. Source analysis uses
`flutter analyze lib test integration_test tool`; bare repository-wide analysis
also traverses old ignored release-source snapshots under `build/` and reports
their unresolved standalone dependencies. Rendered review evidence is local to
`build/ui-review/`. These widget checks do not qualify a new Android device run.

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
The grip follows primary-pointer movement directly; it no longer depends on a
native interactive-resize handoff. Rapid movements coalesce to one native write
at a time, and release saves the final dimensions. Shade, scale and dialog changes
cancel an unfinished drag and retain the last saved expanded size. Bottom
notifications leave the resize corner free.

**Open → Open playlist** and **LIST OPT → Load playlist** read M3U, Unicode M3U8
and PLS v2. All three addition policies apply. **LIST OPT → Save playlist** offers
format selection; Unicode M3U8 is preferred for portable accented names. See
[format rules, encoding limits and fixtures](playlist-formats.md). Parsing fails
before queue mutation. Missing audio files can stay as portable playlist entries;
a subsequent decoder/network failure is recoverable and leaves the imported
queue available for Next. Imported repeated songs get separate runtime IDs, which
unwrap to the actual local or remote locator in the decoder. Export never writes
internal IDs. Explicit imported titles survive playback and subsequent export.
The **List Ops** hit target matches the visible 22×18 PLEDIT button, 22 logical
pixels from the right edge and 12 from the bottom. The previous target was 17
pixels too far left; regressions compare painted button pixels before testing
its center and all four edges at 1x/2x and normal/expanded widths.

## Messages and native windows

Errors show a short **Hiba · részletek** action plus a close button. The banner
expires after 12 seconds; an unchanged native error cannot reappear on every
poll. **Player menu → Last error details** retains the latest error for the
session, without writing diagnostics into preferences. Details use selectable,
scrollable text in a temporary 560×360 window; original geometry and windowshade
are restored. Auxiliary windows are temporarily hidden so their owned z-order
cannot cover a dialog, and their requested visibility is restored afterward.
Pending playlist resize persistence is suppressed during temporary dialogs.
The **Eredeti váltás · bezárás** notice expires after 12 seconds or dismisses
immediately when clicked, including its ×. Dismissal applies to all panels and
repeated playback polling cannot resurrect the same notice. A new transition
boundary may show a new notice. **Player menu → Last transition details** retains
its explanation for the session; raw live-fallback telemetry remains available
after the temporary banner disappears. Notification history is not persisted.
On Windows, error and transition details open in the separate skinned **System
Logs** panel. Visualization presets/settings have another skinned panel. These
windows preserve the main player's dimensions and participate in edge snapping,
Attach and group movement alongside EQ, playlist and visualization. Other readable
dialogs retain the temporary geometry behavior described above.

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

## Historical Winamp research and follow-up ideas — 2026-10-03

The original Classic main/EQ used fixed size or double size; playlist/video/library
windows could be resized at the bottom-right. This matches the implemented size
policy. [Winamp support forum](https://forums.winamp.com/forum/winamp/winamp-technical-support/227242-the-size-of-winamp).

Winamp's help documents balance, playlist selection, M3U/M3U8/PLS saves, global
hotkeys, ReplayGain, library/history/bookmarks, tagging, podcasts, CD functions
and visualization presets. [Official desktop help](https://support.winamp.com/winamp-desktop-player-for-windows).

The classic community visualization formats include **AVS** and **MilkDrop**.
MilkDrop uses editable presets; the author's original implementation/source is
documented at [Geisswerks](https://www.geisswerks.com/about_milkdrop.html).
[AVS upstream](https://github.com/grandchild/vis_avs) distinguishes its rendering
library from its Winamp plugin frontend. WSZ skin loading does not imply native
Winamp DLL plugin support. The subsequent projectM implementation and bounded
preset/PCM proof are documented in [community visualizations](community-visualizations.md)
and [Android proof](android-phone-proof.md). Their current source/licence/device
limits remain in [release readiness](release-readiness.md).

The following ideas preserve the research backlog, rather than an authorized
execution order. Dedicated projectM visuals were implemented later. The current
priority and explicit playback deferral are in [the roadmap](implementation-tasks.md).

| Priority | Feature | Why it helps |
|---|---|---|
| 1 | Jump/search in playlist, drag/drop imports | Fast navigation through large mixed queues |
| 1 | ReplayGain and limiter policy | Consistent loudness between tracks and stations |
| 1 | Global/media-key controls, output device selection | Everyday desktop use outside the foreground app |
| 2 | Stream now-playing metadata and station bookmarks/history | Identify and revisit radio sources |
| 2 | Detailed file information, tag editing, sorting | Better organization without a full library database |
| 2 | Dedicated visualization window with projectM presets | Implemented later; see the community visualization handoff |
| 3 | Media library/smart views, podcasts, modern skins | Larger independently scoped features |
| 3 | Video, CD rip/burn, transcoding and device sync | Legacy parity only if required |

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
application roundtrip remain manual acceptance checks.

Source-display correction on 2026-10-04: **192 Flutter tests passed**, analysis
remained clean and the normal Windows Release build passed. New rendered-pixel
regressions preserve both unit labels at 1x/2x for unknown, 44.1/48/96/192 kHz
and bitrate overflow; accessibility retains exact values, including 44.101 kHz.
The ordinary application was reopened and its unit labels visually checked.

UI regression follow-up on 2026-10-04: **235 Flutter tests passed**, analysis
found no issues, and the Windows Release AOT/device smoke passed. It sends
framework mouse events through the actual rendered playlist grip and verifies
native sizes and saved preferences: 420×320 → 510×380 at 1x; 1020×760 → 920×680
at 2x; then the 550×232 scaled minimum. The first drag occurs with an error
banner visible. A real fixture radio fallback is dismissed by clicking its
rendered playlist banner; owner/child state stays dismissed through another
snapshot while fallback telemetry and history remain intact. Finite seek was
3234 ms and stalled Stop measured 0 ms at millisecond resolution. The ordinary
Release build is restored by the runner after the smoke.

Independent diff review found and corrected overlap-midpoint notice resurfacing;
targeted regressions also cover completion continuity, shaded titles, auxiliary
skin-error cleanup, and pending shade/scale/dialog writes. List Ops tests first
failed at the independently verified painted button center, then passed for its
center and four edges, including the local `base-2.91.wsz` fixture. Synthetic and
built-in cases always run; local WSZ cases skip if that ignored sample is absent.
There are no Rust changes in this follow-up, so the prior Rust/network
qualification above remains the native baseline. Framework-injected mouse
events do not replace physical drag/listening/Alt+Tab acceptance checks.

```powershell
flutter test --no-pub
flutter analyze --no-pub
cargo test --locked --manifest-path native/Cargo.toml --workspace
cargo clippy --locked --manifest-path native/Cargo.toml --workspace --all-targets
.\tests\run-remote-tests.ps1 -Port 18835
# In another terminal for the AOT/device smoke:
python tests/remote_fixture_server.py --ffmpeg C:/path/to/full/ffmpeg.exe --port 18785
.\tests\run-remote-release-smoke.ps1 -FixtureUrl http://127.0.0.1:18785
```

The strict native lint run uses the established baseline allowances:

```powershell
cargo clippy --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp --all-targets -- -A unexpected_cfgs -A clippy::empty_line_after_doc_comments -A clippy::iter_skip_next -A clippy::manual_is_multiple_of -A clippy::field_reassign_with_default -A clippy::assertions_on_constants -D warnings
```

Add three songs; click a row, use arrows/Shift/Ctrl+A, then Delete; verify
only selected rows disappear. Resize playlist from its corner, shade/unshade,
restart and verify size. Switch to another application and back; EQ/playlist
should return together. Try a bad URL: open full error details, close or wait
12 seconds, then inspect Last error details. Move balance while listening to
stereo headphones and double-click center; check source indicators on mono and
stereo tracks. Save M3U8/PLS, load into Winamp, save there and reload into CrossAmp;
include accented titles, a relative path, a live URL and a repeated song.

Focused regression smoke:

1. Load a Winamp skin, drag the playlist bottom-right corner wider/taller and
   smaller at 1x and 2x, then restart. Verify the chosen expanded size returns.
   While an error or transition notice is visible, the corner still works.
2. Click the actual **List Ops** label and its edges: Load/Save/Clear must open
   there, including after widening the playlist.
3. Select Radio or DJ and play a live source. Click **Eredeti váltás · bezárás**:
   the banner disappears in every window and does not return on the next poll.
   A fresh notice should disappear by itself after 12 seconds. Open **Last
   transition details** from the player menu and close the readable dialog.
