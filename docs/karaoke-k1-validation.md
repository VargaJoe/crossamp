# K1 validation — 2026-10-31

Scope: [offline karaoke K1](karaoke-k1.md), Windows x64 and Android ARM64,
`feature/karaoke-k1` from develop `b264ee6`. Seek PR33 is separate/unmerged;
its APK/receipt were preserved and its SHA-256 rechecked. No merge, release,
deployment, public beta change or phone installation was performed.

## Automated checks

| Check | Result |
|---|---|
| `flutter analyze --no-pub lib test tool` | Clean |
| `flutter test --no-pub --concurrency=1 --timeout 2m` |690 passed |
| `cargo test --manifest-path native/Cargo.toml --workspace -- --test-threads=1` |136 passed,20 opt-in ignored; audio120/19, skin15/1, AI1/0 |
| Android `gradlew.bat :app:testDebugUnitTest --no-daemon` |26 passed across6 classes |
| `flutter build windows --release --no-pub` |Normal main entrypoint passed |
| `flutter build apk --debug --target-platform android-arm64 --no-pub` |Normal main entrypoint passed |
| Generated FRB |Installed2.12.0, native/Dart updated together |

Logs are local under ignored `build/karaoke-k1/`. Flutter uses the existing SDK
with targeted SDK/cache execution permissions; no SDK/config migration. The
recursive Gradle test selector hit a cross-drive dependency-plugin task issue;
targeting the app module passed without changing dependencies/configuration.

Parser/storage tests cover BOM/Unicode, offset interoperability, malformed/mixed
text, stable simultaneous duplicates, all import bounds, cancellation/Windows
handle closure, hash identity, same-content aliases, corruption recovery and
restart. UI/session tests cover frame synchronization, stale/paused/seek states,
instrumental/plain/empty sheets, accessibility, Back/fullscreen, pending Start
closure, overlapping settings and offset completion crossing automatic Next.
Native fixtures consume decoded PCM and cover source generations, underrun
silence/stalls, repeat, original position, policy/preferences and failed entry.

## Actual Windows source/render evidence

Test material is an owned1220s8kHz mono WAV resampled through the actual
Rust/Rodio/CPAL owner, with2440 generated500ms lyric groups. Speaker gain is zero;
the existing decoded-PCM spectrum still proves real sample consumption. A
separate Flutter stage engine renders at a known1000×620 viewport. It uses the
same owner as operator/classic controls; this is not fake-backend evidence.

Earlier prototype receipts remain separately under `build/karaoke-k1/`:

- `soak-1`: stage focus incorrectly suspended Windows clock polling; corrected
  by applying foreground/background feed changes on Android only.
- `soak-2`: block anchors produced backwards cue flashes;3104 receipt events,
 619ms raw receipt p95. Corrected with a≤100ms forward-only displayed-group gate.
- `soak-3`:2405 events over20minutes,75ms raw post-frame/native-receipt p95,
  first/last200 mean change−9.955ms. Source/render phase passed, with no accumulating
  drift. A short concurrent run's144ms receipt offset exposed unknown transit.
- Final `soak-4`: measured request/receipt Windows anchor mapping. Final joint
  measurement and window/fullscreen receipt are being collected before PR closure.

The final gate uses the maximum of mapped build/submission error plus measured
native/RPC/IPC/frame-clock bounds and positive lateness of the separate native
snapshot read after post-frame IPC. The later counter bounds actual submission
lateness even for a slow current paint; preserving the build term also bounds
early submission if consumption stalls during paint. A130ms slow-paint regression
and falsification cases prevent model-only false acceptance. The independent
Python verifier checks same-generation data,≥2000 samples,≥95%cuecoverage,
no repeated cue paints,≤100ms p95 and≤50ms first/last200 mean change. It stores
the input receipt SHA-256. Clock domains are native consumed source frames and
display-local monotonic request/frame intervals, with no epoch subtraction.

This measures Flutter frame submission against normalized source time.
GPU raster completion, physical display photons, CPAL output buffering, speaker
latency and audible/display calibration are outside this evidence.

## Android and physical boundaries

ARM64 app and isolated runtime-runner APK compile. The available Pixel4 emulator
is x86_64; installing an x64 engine filtered by the repository's ARM64 packaging
failed `INSTALL_FAILED_NO_MATCHING_ABIS`. The qualified projectM CMake/receipt
requires ARM64 and loads eagerly. No ABI/renderer substitute was used. The task
read-only emulator was stopped. No physical ADB phone was present.

Therefore Android runtime audio, real SAF provider flow/denial, system Back,
Activity recreation, physical listening and focus/hardware interactions remain
unaccepted. Framework Back/fullscreen widget tests are separate evidence.
Windows physical second monitor/hot-unplug and audible/TV calibration remain
owner acceptance too. No hardware claim follows from build or16KiB alignment.

Normal Windows was opened idle on a separate `--data-dir` profile and cooperatively
closed; its saved queue stayed empty. Desktop capture of that frameless root was
unqualified; the stage's Flutter-rendered PNG is a separate artifact.

## Artifacts and reproduction

Final normal candidates and hashes are recorded in ignored
`build/karaoke-k1/handoff.json`; the Android debug candidate has6 ARM64 native
libraries, signature/ZIP16KiB checks and ELF LOAD alignment checks. It is not a
production-signed release and must not replace a personally installed app by
uninstalling its data. The prior seek candidate stays under
`build/seek-audio-congestion/`.

Generate a fresh fixture/profile root with
`python tool/generate_karaoke_reference.py build/karaoke-k1/NEW/fixtures`.
Build `tool/karaoke_smoke.dart` on Windows with `CROSSAMP_TEST=true`, absolute
`CROSSAMP_TEST_SUPPORT=.../NEW/profile`, `CROSSAMP_LIBRARY_FIXTURE=.../NEW/fixtures`
and `CROSSAMP_SMOKE_OUTPUT=.../NEW/report.json` Dart defines. Copy the complete
Release tree to that run's runtime directory before running it, so a later normal
build does not replace loaded DLLs. Existing profiles are refused. After completion:

```powershell
python tool/verify_karaoke_measurement.py build/karaoke-k1/NEW/report.json --output build/karaoke-k1/NEW/verified-measurement.json
flutter build windows --release --no-pub
```

`CROSSAMP_KARAOKE_SHORT=true` runs the same muted window/fullscreen workflow with
a short fixture interval, without claiming20-minute timing acceptance. Android's
isolated ARM64 runner is `tool/karaoke_android_smoke.dart`; its checkpointed Back
actions require an authorized actual ARM64 target. Owner steps are in the
[Hungarian smoke guide](karaoke-k1.md#magyar-kézi-smoke).
