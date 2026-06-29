# Story 11 – Android Mobile Port

**Phase:** 3 – AI & Mobile Port  
**Status:** Not started  
**Priority:** Medium  
**Depends on:** Story 04, Story 05

---

## User Story
> As a user, I want to use CrossAmp on my Android phone with a touch-optimized version of the Winamp skin so that I get the same nostalgic experience on mobile.

---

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
- [ ] Add Android as a Flutter target (`flutter create --platforms=android .`)
- [ ] Set up `cargo-ndk` for Rust cross-compilation to ARM
- [ ] Implement adaptive scale logic in `MainWindow`
- [ ] Integrate `audio_service` for background playback
- [ ] Implement `AudioHandler` delegating to `PlayerService`
- [ ] Configure `AndroidManifest.xml` permissions and foreground service
- [ ] Manual test on Android 10, 12, and 14 (emulator acceptable for 10/12)
- [ ] Measure and optimize APK size

---

## Definition of Done
App installs and runs on Android 10+; music plays in background with media notification; skin is touch-friendly; APK ≤ 50 MB.
