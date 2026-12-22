# Five-minute beta check

The prepared beta update is **0.1.0-rc.6+21**. Use the version and file evidence
shown at [crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/) to confirm which
release the owner has published; local preparation is not proof of a live update.
Peer testing is optional. The `.eu` site defaults to English and `.hu` to
Hungarian; explicit `/en/` and `/hu/` paths keep your chosen language.
[crossamp.netlify.app](https://crossamp.netlify.app/) is an alternative address.
There is no existing tester group or recruitment prerequisite. The owner can
share the live site with coworkers and collect feedback directly.

Use a local audio file you own. Choose the Windows x64 installer or portable ZIP,
the Android ARM64 APK, or the experimental Debian 12 amd64 package.
Compare its SHA-256 with the checksum shown beside that
download before installing. Windows packages are currently unsigned. Android now
supports HTTP/HTTPS, ICY and HLS audio as well as local files; a stream's codec,
network and provider can limit playback. Live sources generally cannot seek.
Earlier accepted checks covered Windows and one moto g72 / Android 13 / API33 /
4KiB phone. Those historical results do not establish RC.6 physical acceptance.
Broader device coverage, actual 16KiB runtime and physical karaoke audio/display
synchronization remain open.

1. Install, or extract the **whole** Windows portable ZIP. Close other CrossAmp
   instances first. For an Android update, install over the existing production
   app without uninstalling or clearing data; an update must use the same key.
2. Open CrossAmp: it should not autoplay. Add your local audio and check
   Play/Pause/Stop, seek, Next/Previous when a second track is available, and volume.
   Listen for unexpected distortion, dropouts or a stuck player.
3. Open the equalizer and visualization. Change one EQ setting; check that the
   visualization renders during playback. On Android, try fullscreen and system
   Back. If you already have a skin or preset, check it without sharing its files.
4. Close and reopen. Check that queue, selected skin and changed preferences
   return without autoplay. If updating an existing installation, compare those
   settings with their state before the update.

For a closer look at individual features, choose one short check:

- **Radio center:** search or add a public station you are allowed to access,
  favorite it and start playback. Check Play/Pause/Stop and that opening/searching
  alone does not start audio. A provider outage is worth reporting separately.
- **Media library and collection:** add a small test folder (Android uses the
  system folder picker), find a track, save a playlist or smart list, then queue
  it. Scanning should leave playback alone. Use disposable media copies if trying
  **Save tags to file**, which intentionally edits the selected source file.
- **System controls:** try a media key or Android notification control and a
  short sleep timer. On Windows, try the output selector only with a known output.
  Check seek feedback on a finite file; live radio is not a seek test.
- **Karaoke:** import an LRC/plain lyric file you may use, or explicitly search
  LRCLIB and save a matching recording. Ordinary Play should drive the open stage.
  Try fullscreen and optional stage playback controls, then return to the player.
  Search/import should not start audio. Timing is line-based; note any audible or
  visible offset on your own output/display without inferring universal sync.
- **Device link:** optionally pair two owned devices on the same private IPv4
  LAN, compare fingerprints and grant only the wanted controls. Approve any
  transfer on the receiver, then revoke the peer or disable linking. Keep pairing
  invitations and personal network details out of feedback.

Report the result to the owner using the contact through which the site was
shared. No public issue tracker or automated upload is required. Include:

- Version/build, package name and whether it was a fresh install or update.
- OS version, Android device model, or Linux display server and audio device.
- On Windows, specify installer or portable ZIP.
- Steps, expected result and actual result, including whether it repeats.
- Audio format and the skin/preset name if relevant; local versus network
  playback and the affected feature. Do not include private stream URLs.
- An optional cropped screenshot or relevant log excerpt, with private paths,
  media titles, URLs and other personal information removed.

See the [RC6 package record](beta-rc6-release.md) for the application
and source manifests. The [release ledger](release-validation.md) tracks
historical checks. The website links to the application downloads, the
matching application source and the dependency materials. No GitHub
account is needed.
