# Android playback and player text follow-up — PR34

Short notifications previously paused CrossAmp permanently: the service requested
`willPauseWhenDucked=true` and treated every focus loss as a permanent interruption.
Music now allows Android's automatic notification ducking without restarting,
seeking or changing the saved player volume. A temporary exclusive interruption
pauses the shared owner and can resume after Android returns focus. A permanent
loss, user transport, noisy route, timer expiry or service teardown revokes recovery.

Complete notification silence is a phone Modes/Do Not Disturb choice with media
sounds allowed. CrossAmp
does not change other apps' notifications or request a new policy permission.
See [Android audio-focus guidance](https://developer.android.com/media/optimize/audio-focus).

## Focus ownership and races

The existing Rust decoder/mixer remains the only audio owner. A temporary loss
invalidates pending start permits but retains the Android focus request and
foreground service so it can receive Gain while the Activity is hidden.
`AudioFocusRecovery` issues a single-use ticket. Both Gain and a confirmed owner
Pause must happen before a resume is dispatched; a fresh loss supersedes the old
ticket. `preparePlayback` validates the ticket again immediately before starting.
A stale automatic resume returns the current native snapshot without issuing Play.

The Dart bridge carries a single-use interruption origin through its own async
Zone, expiring it when the command returns. Parallel user actions and later
descendant callbacks cannot inherit expired authority. User transport cancels native recovery
before waiting in the serialized owner lane. Automatic Play also uses the session
intent guard. Old playing snapshots cannot republish playback while recovery waits.
No media, queue, volume, transition or lyric storage format changes are introduced.

Source: `CrossAmpMediaService.kt`, `AudioFocusRecovery.kt`,
`CrossAmpApplication.kt`, `android_runtime.dart`, and `PlayerSession.command`.

## Shared text and More menu

The default track title used a six-pixel bitmap slot for a seven-pixel proportional
font. Its accents and descenders exceeded both the slot and the forced line box.
The fallback marquee now uses the existing twelve-pixel display area and centers
actual ascent/descent around the font baseline. Compact, fullscreen and shaded
panels retain horizontal scrolling/clipping. Imported TEXT.BMP glyphs and their
original six-pixel coordinates remain unchanged.

Equalizer uses the same popup padding as the other five More entries. Its check
is trailing, with checked accessibility semantics; every action retains a minimum
48-pixel target. The requested five primary controls and six More entries remain.

## Verification

- Targeted Dart focus/backend tests: 13 passed, including concurrent Stop and a
  late automatic resume, focus denial, failed starts and queued interruptions.
- Targeted mobile/skin tests: 102 passed.
- Host raster QA uses actual Segoe UI and Roboto. Old title ink retention was
  89.94% / 91.13%; new compact, fullscreen and shaded retention is 100% for both.
  Imported bitmap raster coverage and menu alignment at text scales 1/2 pass.
- Full sequential Flutter regression: **828 passed**; complete analysis clean.
- Actual API33 platform proof: **18 JVM + 13 instrumentation tests passed** at
  `build/android-system-proof/20261103-003540/result.json`, with matching production
  service/policy hashes. The runner stopped its own fresh per-run emulator.
- Normal same-key ARM64 **v12** APK built and passed V2 certificate, package,
  ZIP16KiB and all six ELF LOAD alignment checks. It is prepared for update;
  the owner could not connect the phone, so no physical v12 install/call test occurred.
- Normal Windows Release also built, with its complete runtime under
  `build/android-polish-20261103/final/windows/`.

Local APK: `build/android-polish-20261103/final/CrossAmp-android-polish-v12-arm64.apk`,
28 489 744 bytes, SHA256
`dea94b3320a3551593e913ee8d6c0f737257749fd249cd01ca070897c31feeaa`.
This is a local test build on the existing PR34, not a public release.
Final local source, artifact and verification hashes: `final/handoff.json`.

The platform proof uses real Android AudioManager requests, MediaSession and the
production service/policy sources, with disclosed Flutter transport/native-pause
stand-ins. It is separate from actual phone calls, physical unplug and listening.

## Manual smoke

1. Play music and receive a short notification: playback position keeps advancing;
   temporary loudness changes follow Android. Test a voice interruption/call and
   return; Pause/Stop during the interruption must prevent automatic playback.
2. Repeat while backgrounded and with a sleep timer. Unplug headphones during an
   interruption; later focus Gain must not resume on speakers.
3. Check `Zug a volga`, accents and long-title scrolling in compact/fullscreen
   and shaded views; repeat with an imported skin.
4. Open More with Equalizer both on/off: all six labels start at the same x position.

Run platform builds and tests serially on the 32 GiB host:

```powershell
flutter analyze --no-pub lib test tool
flutter test --no-pub --concurrency=1
flutter test --no-pub tool/render_title_layout_test.dart
flutter test --no-pub tool/render_title_layout_test.dart --dart-define=CROSSAMP_TITLE_QA_FONT=roboto
./tools/build-android-release.ps1 -BuildNumber 12
```
