# CrossAmp

A Flutter + Rust music player rebuilding the classic Winamp 2.x desktop experience.

**CrossAmp — Classic player feel, new platforms.**

The first public beta, **0.1.0-rc.2+4**, is available for Windows x64 and Android ARM64 at the [HU/EN download site](https://crossamp.vargajoe.eu/). It links to five MEGA packages: Windows installer, portable ZIP, Android APK, matching source companion and third-party notices, plus SHA-256 checksums. [Release scope](docs/release-readiness.md) · [Exact artifacts and validation](docs/release-validation.md) · [Licences](docs/release-licenses.md) · [Privacy](docs/privacy.md) · [Five-minute beta check](docs/beta-testing.md).

Start with the [documentation index](docs/README.md) for the code map, build/test
guides, current support and historical proof. Current feature status and open
acceptance work: [Implementation roadmap](docs/implementation-tasks.md).

The repository remains **private**. Public distribution uses the selected binaries
and matching source/notices on MEGA. The [redacted cleanup report](docs/repository-cleanup.md)
retains the documentation, sensitive-content/history and GitHub audit; repository
visibility and historical cleanup are separate from the public beta downloads.

## Current desktop milestone

- Classic `.wsz` skins on separate main, equalizer and playlist windows.
- Skin bitmap controls, `numbers.bmp` / `nums_ex.bmp`, playlist colors and safe fallbacks for missing optional sprites.
- Toggle and move auxiliary windows, edge snapping, attached group movement, windowshade, 1x / 2x scale.
- Local MP3, FLAC, WAV and OGG Vorbis playback through rodio, with pause, seek, stop, volume and a real 10-band equalizer.
- Typed mixed local/HTTP media/live queues, a separate Add stream dialog, and actual HTTP/HTTPS, ICY and HLS audio playback. See the [qualified support matrix and setup](docs/remote-media-sources.md).
- Shared Windows/Android [Radio center](docs/radio-center.md): open catalog search, manual stations, local favorites/history, logos, ICY now-playing and bounded cancellable reconnect.
- [System controls](docs/system-controls.md): queue play-next/append/search/jump, Windows global/media keys, tray and output selection; shared sleep timer and Android media-session/system output controls.
- [Device link](docs/device-link.md): explicitly enabled private-LAN pairing on Windows/Android, revocable remote controls, verified queue/track copies and playback handoff.
- Unreleased [karaoke K1](docs/karaoke-k1.md): imported LRC/plain lyrics and optional
  LRCLIB search/preview/download directly on Windows and Android,
  per-recording correction and source-time stage; Windows operator/stage windows
  and Android fullscreen share the existing owner. Physical acceptance is pending.
- Separate Windows/Android [Media library](docs/media-library.md): folder/SAF indexing and change tracking, tag views, search/sort, covers, favorites and saved playlists.
- Real PCM spectrum: 20 bars with peak hold, skin `viscolor.txt` colors, click to toggle, clearing on pause/stop.
- Windows MilkDrop through projectM 4.1.8 in a skinned, resizable panel: licensed starter presets, bounded `.milk`/folder and texture import, fullscreen, favorites, lock and timed random switching. Separate skinned preset settings and System Logs join EQ/playlist in snapping and Attach. See [architecture, compatibility and validation](docs/community-visualizations.md).
- File/folder import, queue reorder/remove, shuffle/repeat and saved queue/preferences. Startup never autoplays.
- Choose replacement and play, append and play, or append while keeping playback for files, folders and streams; see [source addition modes](docs/source-addition-modes.md).
- Keyboard/range/multiple playlist selection and batch deletion; resize from the bottom-right grip with nearby panel-size and edge snapping. Visible visualizations keep animating with zero audio input on Pause/Stop; hidden or minimized panels stop rendering. The player menu groups all five windows as checked open/close toggles.
- Winamp M3U/M3U8/PLS import/export preserving repeated entries, real stereo balance and input bitrate/sample-rate/channel indicators. See [classic workflow](docs/classic-workflow.md) and [playlist format rules](docs/playlist-formats.md).
- Pre-load title, artist, album and duration extraction with filename fallback.
- Named EQ presets through the EQ window's **PRESETS** menu, including built-in Flat plus save, replace and delete.
- Original, Crossfade and Beat-synced crossfade modes in **Player menu → Transition between tracks**. Crossfade at 5 seconds is the default; Auto (sustained quiet ending) and manual 1/2/3/5/8/10-second settings persist, and the track-title tooltip explains uncertain-beat fallback.

Windows x64 and Android ARM64 have accepted, bounded local beta checks. Android's final no-PVR APK was heard and its same-key update retained preferences on the Motorola API33/4KiB phone. Windows install/reinstall/uninstall retained data in the local trial. Clean Windows machines, actual 16KiB Android devices and broader reliability remain untested. Linux runner support is implemented but unvalidated; macOS is unvalidated.

Technical gapless playback and radio-style transitions are implemented; [gapless evidence and codec limits](docs/gapless-playback.md) distinguish inserted silence from source padding. See the [playback transitions handoff](docs/playback-transitions.md) for silence removal, overlap, beat synchronization and current validation evidence. Broader transition listening and performance qualification remain pending. Modern Winamp skins (`.wal`), account-based streaming services and AI features remain future work. Compatibility is checked against six local classic skins; arbitrary skin compatibility is not guaranteed.

## Build

Run the build and validation commands in this documentation from the CrossAmp
workspace root. Keep command-line tools on PATH; the community smoke runner also
accepts explicit executable paths through `-Flutter`, `-Python` and `-OpenSsl`.

Validated toolchain: Flutter 3.32.1 / Dart 3.8.1, Rust 1.96.0, Visual Studio C++ desktop tools. Generated Flutter Rust Bridge bindings are included (version 2.12.0).

```powershell
flutter pub get
# Docker Linux containers + Python 3.12+; exact toolchain/setup: docs/ffmpeg-source-build.md
python tools/build_ffmpeg_source.py --output build/ffmpeg-source --build --package
powershell -File tests/setup-remote-backend.ps1
powershell -File tests/setup-visualization-backend.ps1
flutter run -d windows
# Local build output includes the entire Release tree, not just the EXE:
flutter build windows --release
```

For distribution, use the [release packaging process](docs/release-readiness.md)
to stage the pinned runtime, notices and source materials. A raw build directory
is not a qualified release package.

After changing bridge API signatures:

```powershell
cargo install flutter_rust_bridge_codegen --version 2.12.0 --locked
flutter_rust_bridge_codegen generate
```

## Validate

```powershell
.\tests\run-tests.ps1
.\tests\run-gapless-smoke.ps1
.\tests\run-radio-mix-smoke.ps1
.\tests\run-community-visualization-smoke.ps1 -FixtureEncoder C:/path/to/full/ffmpeg.exe
```

This checks analysis, Flutter unit/widget tests and Rust workspace tests, stopping on errors. A working audio output device is needed for the optional native device test and desktop integration test. See [the recovery handoff](docs/classic-player-recovery.md) for exact commands, implementation boundaries and manual checks. See [spectrum implementation and validation](docs/spectrum-analyzer.md) for Release performance checks and the merge checklist. [The original audit](docs/validation-2026-09-14-hu.md) describes the pre-recovery state.

## Code map

- `lib/services/player_controller.dart`: queue, commands, persistence, native backend.
- `lib/services/player_session.dart`: native windows, state synchronization and skin selection.
- `lib/ui/skin/skin_panels.dart`: classic main / EQ / playlist controls.
- `lib/ui/skin/spectrum_analyzer.dart`: spectrum painting and polling.
- `native/audio_engine/src/visualizer.rs`: bounded PCM capture and FFT.
- `native/audio_engine/src/player.rs`: streaming playback and equalizer.
- `native/skin_engine/src/parser.rs`: bounded WSZ archive decoding.

The roadmap and each story distinguish implemented behavior from remaining acceptance work; recovery and spectrum handoffs hold validation evidence. `main` is the release branch; `develop` holds ongoing work. Promotion and tagging remain explicit maintainer actions.

## Android status

Android has a mobile layout, classic skin panels and visualization navigation.
The public beta uses `app.crossamp.player` and the production signing key. Its
final no-PVR APK passed local playback, visualization/fullscreen/system Back and
same-key versionCode2→4 upgrade checks on the Motorola API33/4KiB phone; skin,
queue, EQ, volume, balance and repeat were retained, and the owner confirmed
hearing the normal candidate. The [release validation ledger](docs/release-validation.md)
records these checks separately from earlier APKs in the [phone proof](docs/android-phone-proof.md).
The frozen beta lacks Android remote audio. Unreleased A0 adds
[HTTP/HTTPS, MP3/AAC/ICY and HLS streaming](docs/android-streaming.md) through
the existing Rust PCM owner, with local emulator/JNI proof. Other phones, real 16 KiB devices, broader
lifecycle/interruptions and arbitrary skin/preset compatibility remain
unqualified; successful build/signature/alignment checks do not establish them.
