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

Joe approved three views of the same karaoke session:

| View | Content |
|---|---|
| Settings and stage | Independently scrollable preparation/transport and live lyrics, on one screen. |
| Player and stage | The actual main player with the live stage, on one screen. |
| Fullscreen stage | Only the large, high-contrast stage. |

Use the **Karaoke view** menu to switch. Font size, song delay and source timeline
survive switches. System Back first leaves fullscreen, restoring the previous
view; the next Back leaves karaoke through the existing owner lifecycle.

Combined panes keep stable geometry as cues advance. Only the current lyrics
adapt to their finite visible area when the preferred font would not fit; the
stored font choice is restored when more space is available. Current cues stay
visible without scrolling at the tested portrait/landscape sizes and 1×/2× text.

The mobile toolbar ends with **More**. Primary view controls keep their 48 px
targets; rare actions and Karaoke live in that popup. It is not a horizontal
scroller. Existing player/EQ/playlist, player/visualizer and their fullscreen
states remain available.

## Evidence and build boundary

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

The final frozen application passed active analysis and **805 sequential Flutter
tests**. The host-font render tool passed all eight cases (12 regular images plus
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
4. On Android, **More → Karaoke**. Prepare the owned WAV/LRC fixture, start,
   switch through both combined views and fullscreen. Test Play/Stop and Back;
   repeat with large system text and the keyboard open.
5. Check library/radio changes, output/timer controls and device-link state across
   component close/reopen. Use disposable media copies for tag-write tests.

Automated reproduction:

```powershell
flutter analyze --no-pub lib test tool
flutter test --no-pub --concurrency=1
flutter build windows --release --no-pub
./tools/build-android-release.ps1 -BuildNumber 10
```

`tool/feature_components_windows_smoke.dart` requires `CROSSAMP_TEST=true`, a fresh
absolute support directory and sibling owned `fixtures/` directory, plus an
absolute `CROSSAMP_SMOKE_OUTPUT`. It refuses an existing profile. Copy the complete
Release runtime to the run directory before launching it. It uses muted output,
local generated fixtures and no personal library. Evidence stays under ignored build/.
