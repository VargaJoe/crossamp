# Component windows and karaoke layouts — owner follow-up

Joe's feedback after `7eac2f5` distinguishes matching paint from matching window
behavior. The preceding shared-style pass kept several full feature routes in
the main desktop window. This follow-up replaces that behavior in PR34; Joe merges.

## Windows

Radio, media library, queue search, system controls, device link and About now
open as six native components, alongside the existing player/EQ/playlist and
visualization/karaoke components. Opening them leaves the main player's size,
visibility and selected scale alone. Each component uses the active skin,
drag/close/resize, existing snap/group movement and **Attach panels** placement.
Detail pages and transactional editors belong to their component's Navigator.

Only the main session owns audio, writable libraries, output/timer/hotkey state
and device-link connections/transfers. Child engines keep typed read-only mirrors
and send operations to that existing owner. Hidden components stop polling;
hidden radio cancels its local pending catalog search. Closing a library cancels
pending queue materialization before audio import. Closing device-link UI cancels
pending pairing while existing peers/transfers remain owned by the main session.
Tag writes revalidate the original track ID, locator and native identity.

Core pointers: `PlayerSession.featureRequest`, `PlayerFeatureHost`,
`DesktopFeaturePage`, `FeaturePoller`, remote library/system/device facades.

The resize indicator is shared with the playlist. The default skin uses the same
arrow at 1×/2×; an imported WSZ's PLEDIT corner stays unpainted by synthetic grips.

## One stage, attached or detached

The Windows operator initially includes a stage preview. **Detach stage** opens
the separate stage and removes that preview from the operator. **Show stage**
raises the existing stage. **Reattach stage**, or closing the detached stage,
restores the preview without exiting karaoke while the operator remains open.
Stage fullscreen and monitor selection remain available. Opening/detaching a
stage does not start audio. The native stage keeps its own display calibration.

## Android

The owner correction replaces the earlier **Karaoke view** mode picker with
panel controls matching the visualizer:

| View | Content |
|---|---|
| Main toolbar → Karaoke | Toggle the live stage below the actual main player, in the root composition. Ordinary music Play drives its lyrics. |
| More → Karaoke settings | Open preparation/transport and the stage together, like Visualization settings. |
| More → Fullscreen karaoke | Open the large stage directly; Back returns to the root composition. |

The primary toolbar contains **Main player, Playlist, Visualization, Karaoke,
More**. More contains exactly **Fullscreen player, Fullscreen visualizer,
Fullscreen karaoke, Equalizer, Visualization settings, Karaoke settings**.
The main panel's existing menu remains available inside that panel. The visualizer
and karaoke stage occupy the same lower panel slot; main/playlist/EQ restore the
ordinary composition. Every toolbar target remains at least 48 px.

Opening or enabling a stopped stage does not play music. Enabling it during
playback follows the current recording without loading, seeking or pausing it.
The stage follows the audible recording independently of the settings selection.
Font size, song delay and source timeline survive route changes. Normal playback
continues when leaving settings or hiding the stage; its normal transition
preference is restored when the karaoke override ends.

Combined panes keep stable geometry as cues advance. Only the current lyrics
adapt to their finite visible area when the preferred font would not fit; the
stored font choice is restored when more space is available. Current cues stay
visible without scrolling at the tested portrait/landscape sizes and 1×/2× text.

The toolbar uses the fixed **More** menu, without horizontal scrolling. Existing
player/EQ/playlist, player/visualizer and their fullscreen states remain available.

## Evidence and build boundary

### Android role correction, v11

The normal same-key ARM64 APK is
`build/karaoke-k1/karaoke-roles-v11/CrossAmp-karaoke-roles-v11-arm64.apk`,
28 489 760 bytes, SHA256
`2b7e5c9986083a18d8b2806172abaa4be73a4196d58c2abeddc3913da5b56797`.
Package `app.crossamp.player`, versionCode 11, signature V2 and the existing
certificate match; ZIP16KiB and all six ARM64 ELF LOAD alignments pass.

Active analysis is clean and the frozen application passed **820 sequential
Flutter tests**. A separate host-font run passed all **eight render cases**. Thirteen
current images under `karaoke-roles-v11/screenshots/` cover root player+stage,
settings+stage, an enlarged preferred font and fullscreen at 1×/2× text. The
source lifecycle tests also cover ordinary Play, in-place activation, independent
settings selection, saved transition restoration, Stop/Next/off/import races and
zero automatic LRCLIB requests. Source commit: `6fc9ad8`. Final review also checks
the original player-menu entry and saves for an unrelated preparation recording.

The final normal Windows Release also passed and includes its complete 138-file
runtime in `karaoke-roles-v11/windows/`. Builds and the full test suite run serially
on this 32 GiB host; simultaneous platform AOT builds and widget tests exhausted
memory during an earlier attempt.

The normal v11 update is installed on the moto g72 with `adb install -r`.
UID/dataDir/firstInstallTime are unchanged and the pulled installed APK matches
the hash above. The existing four queue entries remain visible; startup has no
fatal markers. No uninstall or clear-data was used.

The muted physical Android probe passed all 13 checkpoints using generated
WAV/LRC files in a fresh app-private test profile. It exercised the exact toolbar
and More inventory, root Playlist/EQ/visualization, separate settings/fullscreen,
ordinary main-player Play, real consumed PCM/spectrum (peak 0.781), current cue
submission, live stage toggles and independent settings selection. Native source
generation stayed at 1 as playback advanced from 773 ms through 7321 ms across
the toggles and route changes. Two real Android Back events returned fullscreen
and settings to the embedded stage without pausing. Settings → fullscreen → Back
also returned directly to root. Pause froze the cue; Stop remained stopped.

The probe left the normal v11 entry point installed with the original profile.
Evidence: `karaoke-roles-v11/native-phone-report.json`,
`phone-update-receipt.json`, `normal-startup-logcat.txt` and physical captures.
Twenty-five correlated Flutter cue submissions are recorded. This proves the
native source/command path and rendered widgets; physical listening, raster or
display latency, speaker synchronization and a 16KiB device remain separate
acceptance boundaries.

### Prior v9/v10 baseline

The requested same-key **v9** phone update is already complete: `adb install -r`,
version7→9, unchanged UID/dataDir/firstInstallTime, pulled installed bytes matching
the v9 SHA256. Before/after captures retained the existing four queue entries and
visible player settings. There was no uninstall or clear-data. The v9 APK predates
these new component/layout changes; they require a new build number.

Private installation evidence: `build/karaoke-k1/phone-v9-update-20261101/receipt.json`.
Final local artifacts are in `build/karaoke-k1/components-final/`:

- Normal Windows: `windows/cross_amp.exe`, with its complete runtime directory.
- Android v10: `CrossAmp-components-karaoke-v10-arm64.apk`, 28 424 340 bytes,
  SHA256 `47a14f0fefbbc1d1655fed33aad658c77d6d66854b03188eee12d5c64cea8b30`.
- Exact application inputs, artifact hashes and proof: `handoff.json`,
  `native-2/report.json`, `screenshots/`.

Both normal builds passed. APK signature V2 matches the existing phone key;
ZIP16KiB and all six ARM64 ELF LOAD alignments passed. This is not an actual16KiB
device-runtime qualification. Dependencies/native audio sources are unchanged.
After reconnecting the phone, **v9→v10 was installed with `adb install -r`**.
UID/dataDir/firstInstallTime remained unchanged; the pulled installed APK matches
the final v10 hash. Startup showed no fatal markers and the new More toolbar and
existing queue were visible. Evidence: `build/karaoke-k1/phone-v10-update-20261101/receipt.json`.
The v10 contains the new modes, toolbar and landscape fixes. No uninstall or
clear-data was used. Physical listening/mode acceptance remains with the owner.
Physical listening, display calibration and actual Android acceptance are not
inferred from widget tests or package alignment checks.

The prior v10 application passed active analysis and **805 sequential Flutter
tests**. Its host-font render tool passed all eight cases (12 regular images plus
one enlarged-font image). The fresh Windows AOT probe passed all six menu-to-native
component routes, unchanged main geometry/visible EQ+playlist, actual child-to-owner
library/radio persistence, output/timer/device-state IPC, queue-controlled decoded
PCM/spectrum and Pause, detach/reattach, close/reopen and Attach panels. No audio
starts merely by opening/searching/preparing a component.

These results are recorded separately from the earlier K1 20-minute clock
qualification. The new probe does not claim physical speaker/display synchronization
or physical LAN pairing/transfer acceptance.

Visual reproduction: `flutter test --no-pub tool/render_karaoke_layout_test.dart`.
This uses host Segoe UI/Consolas/MaterialIcons, synthetic media/skin palette, actual
KaraokePage view switching and explicit viewport assertions before each capture.
The 12 regular views plus an enlarged-font capture do not substitute for a phone
render/audio test.

## Short manual smoke

1. On Windows, open all six feature components while EQ/playlist remain open.
   Confirm the main window stays at its original size and remains usable.
2. Drag, resize and attach components; repeat with default and an imported WSZ.
   Compare the resize corner with the playlist. Close/reopen a component and
   enter/leave a detail page; closing one must leave the others usable.
3. In karaoke, detach the stage: only the detached stage should show lyrics.
   Raise it, reattach it, detach and close it, then test fullscreen/Escape.
4. On Android, tap **Karaoke** on the main toolbar: the player stays above the
   stage. Start ordinary music with an associated LRC, then toggle the stage off
   and on during playback; position must keep advancing. Open **More → Karaoke
   settings** and **More → Fullscreen karaoke**, then Back to the main view.
   Check the exact primary/More inventory, Playlist/Visualization/EQ switches,
   Play/Stop and retained font/delay; repeat with large text and the keyboard open.
5. Check library/radio changes, output/timer controls and device-link state across
   component close/reopen. Use disposable media copies for tag-write tests.

Automated reproduction:

```powershell
flutter analyze --no-pub lib test tool
flutter test --no-pub --concurrency=1
flutter build windows --release --no-pub
./tools/build-android-release.ps1 -BuildNumber 11
```

`tool/feature_components_windows_smoke.dart` requires `CROSSAMP_TEST=true`, a fresh
absolute support directory and sibling owned `fixtures/` directory, plus an
absolute `CROSSAMP_SMOKE_OUTPUT`. It refuses an existing profile. Copy the complete
Release runtime to the run directory before launching it. It uses muted output,
local generated fixtures and no personal library. Evidence stays under ignored build/.

`tool/karaoke_mobile_roles_smoke.dart` is a separate Android test entry point.
It requires `CROSSAMP_TEST=true`, a fresh 12–48 character lowercase hexadecimal
`CROSSAMP_KARAOKE_ROLES_RUN_ID`, and exact support/fixture/output paths under
`/data/user/0/app.crossamp.player/files/karaoke-roles-v11-<id>/`.
It refuses an existing run root, creates its own WAV/LRC files, normalizes its own
EQ/playlist baseline and preserves the actual rendered More callback lifetime,
including orientation restoration. Checkpoints mirror to the package's external
files directory for ADB. Only `await-fullscreen-back` and `await-settings-back`
request host `KEYCODE_BACK`. Always restore the normal same-key APK with
`install -r` after this isolated probe; it never uses the normal player profile.
