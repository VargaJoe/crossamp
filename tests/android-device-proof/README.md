# Android device-link runtime proof

`./tests/run-android-device-proof.ps1 -PrepareOnly` prepares and analyzes an isolated Flutter application under a fresh ignored `build/android-device-proof/<timestamp>/app`. It copies exact production Dart files and records their SHA256 hashes. Resume the same prepared sources with `-PreparedRun <absolute-run-directory>` to build and run; if production sources have changed, prepare a new run instead.

The dedicated `app.crossamp.devicelinkproof` package runs seven proof checks on an owned, read-only, headless `Pixel_4` emulator (default port 5586), then saves structured results. The runner refuses existing emulator serials, installs only this dedicated package, never resets a personal emulator, and stops only its own emulator process. Flutter and Android SDK paths are configurable.

The scope is actual Android Dart `HttpServer`/HTTP sockets, ChaCha20-Poly1305 authenticated pairing, approved permission subsets, bidirectional RPC and revoke; exact production `DeviceLinkPlayer` and `PlayerController` file hashing/copy, duplicate queue occurrence IDs, preserved library IDs, queue append without playback change, and playing/paused handoff seek-before-play. Cancellation checks cover a modeled local owner intent and authenticated peer revocation.

`tool/device_link_fixture.dart` supplies a fake `AudioBackend`. The harness uses a disclosed thin command/intent dispatch shell in place of `PlayerSession`. Rust/JNI is never initialized, no audio is decoded or played, and no media permission or personal file access is requested. This does not qualify the full production APK, native audio, Flutter product UI, physical phones, or a Windows-to-Android LAN path. Those need their separate acceptance evidence.

Evidence includes exact copied/current source hashes, runner/APK hashes, dependency/analysis/build logs, emulator identity/logcat, `android-result.json`, and the final `result.json`. Only a final result with `passed=true` qualifies this harness.

Accepted local run: `build/android-device-proof/20261028-193934/result.json`, `passed=true`, all seven checks on Android x64 in 25.384 seconds. The copied/current production hashes matched, including the bounded response deadline. The owned emulator was stopped afterward and `adb devices` was empty. Earlier preparation/build attempts remain as unqualified evidence when source hashes changed; the preceding Android run's seven passing checks do not replace this final qualified result.
