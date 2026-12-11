# CrossAmp

CrossAmp is a Flutter and Rust music player for Windows and Android. It
plays local files and internet radio, supports classic WSZ skins and
MilkDrop presets, and can transfer playback between paired devices on a LAN.

[Project website](https://crossamp.vargajoe.eu/) · [Hungarian website](https://crossamp.vargajoe.hu/)

## Source and licence

Copyright (c) 2026 VargaJoe. Read [NOTICE.md](NOTICE.md) and the
[Mozilla Public License 2.0](LICENSE) for the application terms.
Artwork and dependencies carry separate terms. The revision is recorded in
`SOURCE_REVISION`. This is a source snapshot, without Git history, local
media, signing credentials or prebuilt native libraries.

## Build from the snapshot

Start in the extracted directory on Windows x64. The reference environment
uses Flutter 3.32.1 with Dart 3.8.1, Rust 1.96, Visual Studio 2022 with the
C++ desktop workload, CMake, Python 3.12 and PowerShell 7. Use Docker with
Linux containers for the pinned Windows FFmpeg build. For Android add the
Android SDK, NDK 27.0.12077973, JDK 17 and the Rust aarch64-linux-android
target. Prepare the vendor sources using the supplied recipes. First-time
setup requires internet access.

```powershell
flutter pub get
cargo fetch --locked --manifest-path native/Cargo.toml
cargo test --locked --manifest-path native/Cargo.toml --workspace
python tools/build_ffmpeg_source.py --output build/ffmpeg-source --build --package
./tests/setup-remote-backend.ps1
./tests/setup-visualization-backend.ps1
python tools/release_inventory.py --platform windows --output build/release-readiness/audit
python tools/prepare-release-notices.py
flutter build windows --debug
```

For Android, prepare the Windows visualization source first as above,
then run these additional commands.

```powershell
./tests/setup-android-visualization-backend.ps1
python tools/release_inventory.py --output build/release-readiness/audit
python tools/prepare-release-notices.py
flutter build apk --debug --target-platform android-arm64
```

The generated notices are needed before Flutter builds and widget tests.
The inventory can report missing binary evidence during a first build.
These commands produce development builds, not signed official releases.
Use a separate test device or emulator for a self-signed Android build.
Keep an existing installation with user data intact.

## Code map

- `lib/` contains the Flutter player, shared session and platform services.
- `native/audio_engine/` contains the Rust playback engine and Flutter bridge.
- `native/skin_engine/` contains the `crossamp_skin` library.
- `windows/runner/` and `android/app/src/main/` contain the platform hosts.
- `assets/visualizations/` contains preset provenance and licence texts.
- `test/` contains Flutter tests. Run `flutter test --no-pub` after setup.
