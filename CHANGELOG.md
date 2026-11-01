# Changelog

## Unreleased

- Add user-triggered LRCLIB search, result/recording duration comparison, exact
  preview acceptance and persistent offline LRC/plain lyrics on Windows/Android.
  No audio upload, account, autoplay or external file chooser is required.

- Add offline K1 karaoke: bounded LRC/plain lyrics import, persistent recording
  identity/delay, native source-clock anchors and session Original policy.
  Windows operator/stage windows and Android landscape/fullscreen share one
  audio owner. Physical display/phone/listening acceptance remains separate.

- Add queue play-next/append/search/jump with stable occurrence/library identity.
  Add Windows global/media keys, tray controls, per-app audio output selection
  and sleep timer; extend Android media-session metadata/actions, system output
  picker/settings and monotonic background sleep timer on the existing owner.

- Add a persistent Windows/Android media library separate from the queue, with
  root-folder/SAF indexing and change tracking, tag views/search/sort, covers,
  favorites and saved playlists that preserve repeated occurrences.

- Add a shared Windows/Android Radio center with account-free Radio Browser
  search, mirror discovery/failover, manual stations, local favorites/history,
  logos and ICY now-playing. Bound live reconnect with cancellable backoff.

- Play Android HTTP/HTTPS media, MP3/AAC/ICY radio and HLS through a bounded
  Media3 PCM adapter into the existing Rust audio owner, EQ and visualizations.
  Enable the stream dialog and mixed local/remote queue, finite seek and
  ephemeral now-playing metadata. Include Android decoder licenses/source pins.

- Bring the website's graphite and signal-green identity to the default player,
  EQ, playlist and menus, with distinct transport controls and the Signal gate
  logo on the main panel.
- Move the EQ preset menu onto the right-hand PRESETS button. Keep ON as the EQ
  toggle and show AUTO as unavailable until automatic preset loading exists.
- Align skinned playlist title buttons and omit the inactive duplicate footer
  transport using the skin's own background artwork.

## 0.1.0-rc.2+4 — first public beta

- Live HU/EN site at [crossamp.netlify.app](https://crossamp.netlify.app/), with
  five MEGA package links and SHA-256 checksums: Windows x64 installer/portable,
  Android ARM64 APK, matching source companion and third-party notices.
- Clean no-PVR projectM source, exact patches and source-built FFmpeg materials;
  extracted-source rebuild/replacement and ordinary app playback/rendering passed
  on Windows and Android within the recorded local scope.
- Final normal Motorola API33/4KiB playback/listening and same-key code2→4 update
  accepted; skin, queue, EQ, volume, balance and repeat retained. Windows local
  install/reinstall/uninstall retained-data checks passed.
- Repository stays private. Actual 16KiB-device runtime, clean Windows machine,
  cross-version installer update and broader reliability remain unrun. Android
  remote playback is unavailable. Own-domain hosting uses `crossamp.vargajoe.eu` as primary and `.hu` as a
  redirect, retaining path/query. Routing is configured through public build
  environment variables; Netlify manages HTTPS. DNS propagation can take time.

## 0.1.0-rc.1 — partial local preparation

- Approved CrossAmp Signal gate identity, platform icons/splash and HU/EN site.
- Dedicated offline About/privacy/component-licence views; native/Rust SPDX and
  copied notices, checksum-verified MPL source archives and partial source companion.
- Build 3: Android About/legal pages use system Back without an app arrow;
  full offline Flutter/package licence text stays accessible. Desktop navigation
  retains its Back controls. Builds 1/2 keep their separately recorded phone proof.
- Production Android `app.crossamp.player` signing without debug fallback;
  Windows metadata, retained legacy support root, complete per-user packages.
- Android unavailable remote-source feedback, preserved mixed playlists and
  playable-local traversal. Original imported skin/preset/texture bytes retained.
- Frozen build receipts, SHA256 manifests, signature/ZIP/ELF checks and local
  verified downloads. Public publication, final phone acceptance, complete
  FFmpeg source and remaining modified-library runtime acceptance remain blocked.
