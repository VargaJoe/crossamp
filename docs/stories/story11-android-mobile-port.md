# Story 11 – Android Mobile Port

**Phase:** 3 – AI & Mobile Port  
**Status:** Partial — Android scaffold only; phone app unvalidated
**Priority:** Medium  
**Depends on:** Story 04, Story 05

---

## User Story
> As a user, I want to use CrossAmp on my Android phone with a touch-optimized version of the Winamp skin so that I get the same nostalgic experience on mobile.

---

## Verified state — 2026-09-19

**Implemented:** Flutter Android project and Cargokit/NDK wiring exist.

**Remaining / scope:** No validated phone APK/runtime; mobile navigation must replace desktop auxiliary windows. Touch layout, audio focus/background service/media controls, file access, device tests and APK-size measurement remain open. Android 10/12/14 below are the original test targets, not a current support guarantee.

**Evidence:** `android/`, `rust_builder/android/build.gradle`, `lib/main.dart`, `lib/services/player_session.dart` (`_syncPanels`). See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. The app builds and runs on Android 10+ (API 29+).
2. A **touch-optimized layout** adapts the 275×116 skin to phone screen widths (360–430 dp):
   - Controls are scaled up to a minimum 44×44 dp tap target.
   - The player can optionally run in a **2× scaled mode** (550×232 dp) for readability.
3. All Phase 1 features work on Android: skin rendering, local file playback, playlist.
4. Audio continues playing when the app is in the background (foreground service / media notification).
5. A **persistent media notification** with Play/Pause/Next/Prev controls is shown in the Android notification bar.
6. The app requests only necessary permissions: `READ_MEDIA_AUDIO` (Android 13+) or `READ_EXTERNAL_STORAGE` (≤ Android 12).
7. APK size is under 50 MB (excluding the optional AI model).

---

## Technical Notes

### Flutter: Adaptive Layout
- Detect platform via `defaultTargetPlatform == TargetPlatform.android`.
- Apply a `Transform.scale` factor based on screen width:
  - Width < 400 dp → scale 1.3×
  - Width ≥ 400 dp → scale 1.6×
- Touch targets: wrap small sprite buttons in a `GestureDetector` with a larger hit-test area (use `HitTestBehavior` or a `SizedBox` wrapper).

### Android Background Audio
- Use `audio_service` Flutter package for background playback and system media controls.
- Implement `AudioHandler` that delegates to `PlayerService`.
- Foreground service keeps the audio thread alive when app is backgrounded.

### Rust on Android
- Cross-compile Rust to `aarch64-linux-android` and `armv7-linux-androideabi`.
- Use `cargo-ndk` for the build pipeline.
- Ensure `flutter_rust_bridge` native library is included in the APK's `jniLibs`.

### Permissions
- Declare `READ_MEDIA_AUDIO` in `AndroidManifest.xml`.
- Use `permission_handler` Flutter package to request at runtime.

### Build
- `flutter build apk --release` for a universal APK.
- `flutter build appbundle` for Play Store submission.

---

## Tasks

- [x] 11.1: Android Flutter target scaffold
- [ ] 11.2: Cargokit/NDK wiring exists; ARM build unvalidated (partial)
- [ ] 11.3: Phone layout/navigation and touch adaptation
- [ ] 11.4: Background audio service
- [ ] 11.5: Media-session controls/AudioHandler
- [ ] 11.6: Media/file access and foreground-service manifest setup
- [ ] 11.7: Android device/version validation (validation pending)
- [ ] 11.8: APK size measurement/optimization (validation pending)

---

## Definition of Done
App installs and runs on Android 10+; music plays in background with media notification; skin is touch-friendly; APK ≤ 50 MB.
