# Build CrossAmp from source

Use the repository root or the directory extracted from an official
`CrossAmp-source.zip`. Each release archive records the source commit in
`SOURCE_REVISION`. It includes the [code license](../LICENSE), the
[artwork license](../licenses/CrossAmp-artwork.txt) and
[component notices](../NOTICE.md). Native dependencies are built separately.

## Linux beta

The development target is Debian 12 amd64 with X11 or XWayland. The player
uses the default ALSA output, the distribution's FFmpeg for streams and a
separate GLX process for MilkDrop. The renderer needs OpenGL 3.3. Desktop
docking depends on global window positions. Native Wayland, a physical audio
device and hardware GPU drivers require separate testing.

Use Flutter 3.32.1 (Dart 3.8.1), Rust 1.96 via rustup with the stable toolchain,
Python 3.11+, CMake, Ninja, clang, pkg-config, GTK 3, ALSA, GLEW, X11 and GL
development headers. The build downloads and verifies projectM 4.1.8 using
the repository's existing source checks and shader patch. Run these commands
at the root of a Linux checkout or a source snapshot containing these tools.

```bash
bash tools/linux/build.sh
bash tools/linux/package-deb.sh
build/linux/x64/release/bundle/cross_amp
```

For an experimental release candidate, use
`bash tools/linux/package-deb.sh --experimental-release` after building
the matching release source. The default command produces a local test build.

The package under `build/linux/` installs a menu entry and the
`crossamp` command. Pass the exact package path printed by the script to
`sudo apt install`, prefixed with `./` for a relative path. Remove with
`sudo apt remove crossamp`. Settings live under
`${XDG_DATA_HOME:-$HOME/.local/share}/app.crossamp.player` and remain after
removal. Use Ctrl+O for files, Ctrl+K for a skin, Ctrl+E and Ctrl+L for panels
and Ctrl+Shift+V in the main window for the visualization.

The package records its source revision in the dependency index in
About and in `/usr/share/doc/crossamp/copyright`. Use that checkout and
retain any local edits to reproduce the build. For RC.6, use the matching
`CrossAmp-source.zip` and Linux dependency materials. The package includes
both `LICENSE` and `licenses/CrossAmp-artwork.txt` under
`/usr/share/doc/crossamp/`. About also provides the bundled dependency texts.

### Isolated Linux test from a Git checkout

The Docker recipe and Night Shift test skin are in the Git repository.
This Bash example builds committed files in a fresh container without mounting
the checkout, the host display, audio devices or the user's home directory.

```bash
set -euo pipefail
docker build -t crossamp-linux:desktop tools/linux
container=$(docker run -d --shm-size=512m crossamp-linux:desktop sleep infinity)
trap 'docker rm -f "$container" >/dev/null' EXIT
git archive HEAD | docker exec -i "$container" tar xf -
git rev-parse HEAD | docker exec -i "$container" tee SOURCE_REVISION
docker exec "$container" bash tools/linux/build.sh
docker exec "$container" bash tools/linux/package-deb.sh
docker exec -e CROSSAMP_SMOKE_PICKERS=1 "$container" bash tools/linux/smoke.sh
docker exec "$container" flutter test --no-pub --concurrency=2
docker exec -e CARGO_PROFILE_TEST_DEBUG=0 "$container" cargo test --locked --manifest-path native/Cargo.toml --workspace -j 1 -- --test-threads=1
mkdir -p build/linux
docker exec "$container" bash -c 'cd build/linux && tar -cf - smoke crossamp_*_amd64.deb' | tar -C build/linux -xf -
```

The smoke test drives the ordinary release executable in Xvfb with Openbox,
a temporary profile and a private PulseAudio null sink. It checks the three
classic windows, EQ, transport, visualization and exit. It measures the
monitor signal for a generated local 440 Hz WAV and an 880 Hz loopback MP3
radio stream. No public station or microphone is used. Inspect the screenshots
under `build/linux/smoke`. With `CROSSAMP_SMOKE_PICKERS=1` the test also
starts a second, empty profile and opens the skin and WAV through Zenity.
The Linux inventory in `build/linux/notices` is
for development only. It does not qualify a package for publication.

To exercise a restored preset instead of the bundled Stereo Aurora, run
`CROSSAMP_SMOKE_PRESET="extras/showcase/CrossAmp - Halo Drift.milk" bash tools/linux/smoke.sh`
inside the test environment. Keep audio tests separate from heavy compiler
jobs on small machines. The crossfade tests enforce a preparation deadline.

## Windows

Use Windows x64. The reference environment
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

## Android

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
