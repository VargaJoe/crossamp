# Five-minute beta check

The first public beta is **0.1.0-rc.2+4**, available at
[crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/). Peer testing is optional;
The `.hu` address redirects to this primary site. New DNS records may take time
to reach every resolver; https://crossamp.netlify.app/ remains an alternative.
There is no existing tester group or recruitment prerequisite. The owner can
share the live site with coworkers and collect feedback directly.

Use a local audio file you own. Choose Windows x64 installer/portable ZIP or the
Android ARM64 APK, and compare its SHA-256 with the site's checksum file before
installing. Windows packages are currently unsigned. Android remote playback is
unavailable. Accepted local tests cover Windows and one Motorola API33/4KiB
phone; other devices, actual 16KiB runtime and broader reliability are untested.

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

Report the result to the owner using the contact through which the site was
shared. No public issue tracker or automated upload is required. Include:

- Version/build, package name and whether it was a fresh install or update.
- Windows version, or Android model/version; installer versus portable on Windows.
- Steps, expected result and actual result, including whether it repeats.
- Audio format and the skin/preset name if relevant; whether playback was local.
- An optional cropped screenshot or relevant log excerpt, with private paths,
  media titles, URLs and other personal information removed.

The [release ledger](release-validation.md) holds exact artifact evidence and
the [release scope](release-readiness.md) lists remaining validation. Matching
source and third-party notices are available beside the binaries; repository
access is not needed for this check.
