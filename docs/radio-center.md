# Radio center — milestone 1

Unreleased Windows and Android feature work, stacked on the
[A0 Android streaming implementation](android-streaming.md). Frozen beta
downloads keep their earlier capabilities.

Open **Open media → Radio center** or **Player menu → Radio center**. Both
platforms use the same English route. Search by name, country (name or two-letter
code), language and genre/tag; star a result, revisit History, or save a named
station in Manual with an HTTP/HTTPS/ICY stream and optional logo URL. Desktop
uses the existing readable 560×360 window and restores geometry on Back. Phone
pages scroll with the keyboard open, including landscape. Every station exposes
replacement-and-play, append-and-play and append-keep-state.

## Catalog and local data

`lib/services/radio_catalog.dart` follows the
[official Radio Browser contract](https://api.radio-browser.info/): DNS discovery
through `all.api.radio-browser.info`, reverse lookup, randomized mirrors and
bounded failover. `/json/servers` is the DNS-restricted fallback. Mirrors use
HTTPS with normal platform certificate checking. Explicit GET searches send a
descriptive CrossAmp User-Agent, with three mirror attempts, an eight second
request deadline, 2 MiB response limit and at most 100 requested results (50 by
default). Search replacement, Cancel and Back invalidate pending operations and
close their clients. DNS futures can finish within their own deadlines without
publishing stale results. No account/key, vote, click counter, registration or
public write is used.

Identity is `stationuuid`, never a mirror's numeric ID. Validated `url_resolved`
is preferred, falling back to a valid original URL. Manual IDs derive from the
normalized stream URL. Unsafe/unsupported rows are skipped; sources and logo URLs
accept credential-free HTTP(S) only. ICY input is normalized to HTTP. Broken
logos use a radio icon. Logos load when visible; their URLs/metadata are saved
locally, not an offline image collection.

`radio.json` sits beside `player.json`, independent of the queue. It stores up
to 500 favorites, 500 manual stations and 50 recent distinct stations. History
records a selected live source entering the playing state, including after
background library initialization. Names, logo URLs, country/language/tags persist.
Serialized temporary-file writes replace state atomically. Invalid data is
preserved as `.corrupt-*`; saving is disabled if the original cannot be preserved.
I/O failures are visible. Saved stations remain available without the catalog.

## Playback and reconnect

Actions use the main `PlayerSession` and `PlayerController.addSource`.
Source deduplication and imported occurrence identities retain their existing
[contracts](source-addition-modes.md). Named radio rows protect their display
metadata; ephemeral ICY `streamTitle` never replaces a saved name or enters
persisted queue data.

Windows FFmpeg and Android Media3 still feed the same Rust PCM/output owner, EQ,
spectrum and visualization path. This milestone adds no decoder/output/focus
owner or TLS/HTTP exception.

Live failure/end schedules at most three loads after 2, 5 and 10 seconds. Only
30 seconds of playback replenishes the budget. Player title and radio route show
waiting, connecting and exhausted states. Play starts a fresh cycle. Stop, Pause,
Next, Previous, queue clearing and an explicit new source that starts playback
cancel old retries. Generation checks suppress queued/in-flight retry Play
continuations; Stop/Pause/navigation invalidate again at command execution.
An initially failed station can retry while the old local/finite source continues.
Append-keep-state preserves the current playback/retry intent. Finite HTTP/local
endings do not trigger retries and keep existing seek behavior.

## Verification and limits — 2026-10-28

- 491 Flutter tests passed; active-source analysis is clean. Tests cover local
  HTTP catalog fixtures, failover/cancellation, corruption/persistence, startup
  history races, named ICY data, bounded/exhausted retries, initial connection
  failures, delayed Play/Stop, finite seek, queue modes and phone/desktop/keyboard
  layouts.
- Muted Windows Release AOT queried the public catalog through this client,
  received real fixture ICY metadata and PCM in the shared spectrum, restored
  favorites/history, preserved append state, sought finite HTTP audio, reopened a
  disconnected live source and stayed stopped beyond pending backoff. It also
  opened/closed the actual route and restored the desktop window.
- The normal Android ARM64 debug APK builds. No new physical-phone listening,
  public-radio soak or broad device acceptance is claimed. Full app execution
  on x64 emulation is outside the existing ARM64 projectM build. A0's separate
  real MediaCodec/JNI evidence retains its documented scope.

```powershell
flutter analyze --no-pub lib test integration_test tool/radio_center_smoke.dart
flutter test --no-pub
./tests/run-radio-center-smoke.ps1
flutter build apk --debug --no-pub --target-platform android-arm64
```

The smoke entrypoint requires test mode and an absolute fresh profile before
application startup, and refuses existing player/radio state. The Windows runner
creates that isolated profile/loopback server, mutes output,
records `report.json`, stops only its own processes and restores the normal
Windows build in `finally`. It uses the existing qualified FFmpeg runtime and a
separate full FFmpeg fixture encoder. The public catalog results are not played.
Hosted CI, release and deployment remain separate from these local checks.
