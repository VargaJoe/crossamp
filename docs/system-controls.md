# System controls (M5, unreleased)

Windows and Android share queue insertion, append, search and exact-occurrence
jump commands. Open **Queue · search and jump…** in the player menu, or Ctrl+J
on desktop. Search matches title, artist, album and locator; a number selects
that one-based queue position. A row plays that occurrence immediately.
**Play next (Shuffle off)** inserts new tracks after the selected occurrence,
or moves an existing occurrence there, and selects queue order. It keeps the
current playback/position. Library and playlist imports retain separate stable
library IDs and unique queue-occurrence IDs, including repeated tracks.
Append keeps transport state. File/folder, playlist and library materialization
results are rejected after a newer transport/queue intent, including system
Pause, Stop, Next, toggle, jump, seek, output switch and timer expiry.

Open **System controls · output and sleep timer…** for the platform controls.
All system transport callbacks use the persisted session/controller command
lane. Toggle decides from the latest native state inside that serialized lane.
History continues to observe actual owner snapshots; output reopening/seek wait
does not count as listening time. The existing Rust PCM/EQ/spectrum/projectM
owner remains the sole audio owner.

## Windows

- Global media Play/Pause, Next, Previous and Stop; Ctrl+Alt+Space, Right,
  Left and S. The setting is persisted in `system-controls.json`. Each
  `RegisterHotKey` registration uses `MOD_NOREPEAT`; collisions are listed
  individually and successful registrations remain usable. The app does not
  steal a registered key from another process. Focused `WM_APPCOMMAND` handling
  avoids duplicate media-key toggles. Global registration is owner-window only.
- Tray menu: Open, Play/Pause, Next, Previous, Stop, Quit. **Hide to tray** is
  explicit; closing the player still exits. Dialog geometry settles before
  hiding. A Dart visibility guard covers late auxiliary-engine startup and
  periodic panel synchronization. Native restore retains the prior visible
  panel set and restores minimized placement. `TaskbarCreated` re-adds the icon;
  if the icon cannot be restored, the player becomes reachable again.
- Output selection enumerates actual CPAL/WASAPI output IDs and names on the
  Rust owner thread. It affects CrossAmp only and lasts for the session.
  Selecting System default resolves the current Windows default. Explicit
  missing endpoints fail visibly rather than choosing another speaker.
  A candidate output/source is prepared silently; failures retain the former
  route. The former audible player is dropped before the candidate plays.
  Finite tracks retain position and playing/paused/stopped state, queue,
  volume, balance, EQ and visualization capture. Live/unknown-duration streams
  reconnect from the current live point. An active overlap restarts the visible
  occurrence at its current position and retains the transition setting.
- Session-scoped sleep timer, presets and 1–1440 custom minutes; cancel/replace
  is supported. Expiry issues the same Stop command as the visible controls.
  It stops playback, including radio; it does not suspend/shut down Windows.
  If Windows itself is asleep, the process handles expiry when it resumes.

## Android

The application-owned Flutter engine, existing foreground media service and
Rust player remain the owners. Android media-session/notification, media-button,
headset and lockscreen callbacks reach the same Dart command lane. Metadata now
includes title, artist, album and known duration; state uses Android's elapsed
clock. Live/unknown-duration streams do not advertise Seek, stale duration is
removed, and unsupported seek callbacks are rejected. Next/Previous availability
comes from the queue where supplied. Notification Previous/Play-or-Pause/Next/
Stop actions and focus/noisy-route handling remain on the existing service.

Short notification focus now uses Android's automatic music ducking and keeps
playback/position running. Transient exclusive focus loss pauses and may resume
once both Android Gain and the owner Pause are confirmed. User transport,
permanent focus loss, a noisy route, timer expiry or teardown cancels recovery;
late automatic starts are rejected. The service retains its focus request during
the interruption. See [the Android follow-up and validation](android-playback-polish-2026-11-03.md).

Output labels describe Android system routing and connected devices. They are
informational, not a measured or forced CrossAmp endpoint. API34+ with an active
session opens `MediaRouter2.showSystemOutputSwitcher()` from the foreground
Activity. If unavailable, or on older Android, the app opens supported Android
Bluetooth/sound settings. The visible result explains the path used. Android
controls routing; CrossAmp does not alter global routing settings itself.

The sleep deadline belongs to the Application/process, survives Activity and
Service recreation, and uses `elapsedRealtime`, independent of wall-clock edits.
A foreground playback wake lock and native Handler check the deadline. Expiry
clears the deadline before callbacks, invalidates outstanding focus/start permits,
pauses through the existing native-owner worker and submits Dart Stop. Prepare
and finish also check the deadline so a late asynchronous start cannot resume
after expiry. Cancel/replace and explicit app exit clear the timer. Process death
clears both playback and the timer; no persistent alarm/exact-alarm permission is
requested. This is a playback timer, not an OS shutdown timer.

## Source and validation

- Dart: `lib/services/system_controls.dart`, `player_controller.dart`,
  `player_session.dart`, `android_runtime.dart`; `lib/ui/queue_tools_page.dart`
  and `system_controls_page.dart`. FRB output APIs are generated from
  `native/audio_engine/src/api/player.rs`.
- Windows: `windows/runner/system_controls_host.{h,cpp}` and FlutterWindow;
  Rust `player.rs` and `output_devices.rs`.
- Android: `AndroidSystemControls.kt`, `SleepDeadline.kt`, `SystemPlayback.kt`,
  `CrossAmpMediaService.kt` and `CrossAmpApplication.kt`.
- `flutter analyze --no-pub lib test integration_test`
- `flutter test --no-pub --concurrency=1 --timeout=2m`
- `cargo test -p rust_lib_cross_amp player:: -- --nocapture` (from `native`):
  34 passed, 4 deliberately ignored. Separate opt-in muted real Windows output
  test `player::output_switch_tests::real_output_switch_is_muted_and_preserves_play_pause_stop`
  passed with `-- --ignored --exact --nocapture`.
- `tests/windows-system-host-proof.ps1`: MSVC `/W4 /WX`, 22 real desktop checks
  including actual SendInput no-repeat and hotkey collision/recovery. Requires
  actual desktop access; sandbox-only execution cannot register shell resources.
  Explorer restart is represented by the documented broadcast, not a shell kill.
- `tests/run-system-controls-smoke.ps1`: isolated fresh profile/synthetic tone,
  muted Release AOT FRB/backend/queue/history/PCM/output/timer/route proof. Its
  external driver posts native hotkey/tray events into the actual runner;
  physical keyboard delivery is covered separately by the native proof.
  The normal Windows Release build is restored afterward.
- Android production JVM tests use `:app:testDebugUnitTest`. The standalone
  `tests/android-system-proof/run.ps1` compiles exact production service/policy
  sources and records hashes. It uses actual Android MediaSession/foreground
  service/clock/output UI with stub Flutter transport and a counted native
  pause adapter. It is not a complete Flutter/Rust app or a physical-phone proof.
  Final API33 run `build/android-system-proof/20261028-185150/result.json`
  passed all 12 JVM and 9 instrumentation cases with matching production-source
  hashes, including real MediaSession/media-key dispatch, background expiry,
  cancellation/replacement, late start rejection, Service recreation and the
  actual older-platform settings UI. API34+ picker runtime remains unverified:
  the isolated API36 emulator's prolonged first boot prevented a completed run.
  Its API use is compile-checked and follows the official API34 contract.

Physical headphone/media-button/lockscreen listening, device unplug/reconnect,
broad provider/device coverage and longer soak remain unverified for this new
head. The ARM64-only projectM build still prevents a full x64-emulator app proof.
Frozen beta/source packages and personal profiles/installations are unchanged.

Platform contracts: [RegisterHotKey](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-registerhotkey),
[Shell notification icons](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shell_notifyiconw),
[Android system output switcher](https://developer.android.com/reference/android/media/MediaRouter2#showSystemOutputSwitcher()),
[Android MediaSession](https://developer.android.com/reference/android/media/session/MediaSession).

See [feature sequence/roadmap](implementation-tasks.md), [collection tools](collection-tools.md),
[media library](media-library.md) and [Android streaming](android-streaming.md).
