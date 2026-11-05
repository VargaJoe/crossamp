# Media library (unreleased)

Open **Media library...** from Open or the player menu on Windows and Android.
The library is separate from the current playback queue. Adding or rescanning a
music source never starts audio or replaces that queue.

Add a Windows root folder or choose an Android document-provider folder using
the system Storage Access Framework (SAF) picker. MP3, FLAC, WAV and Ogg/Vorbis
are indexed recursively. Browse tracks, artists, albums, genres and years;
search combines words across tags and locations. Sort by title, artist, album,
year or index order. Embedded covers are read by the platform metadata backend;
Windows also recognizes cover.jpg/png and folder.jpg/png beside the audio.
Missing or unreadable covers use the music icon.

Select tracks to replace the queue and play, append and play, or append while
keeping playback. Selection resolves all files before importing through the
existing queue occurrence API. A missing file or revoked SAF grant leaves the
queue untouched. Stop or another transport/source command invalidates a pending
library enqueue before an asynchronous Android copy can start playback.

Favorites belong to this local library. Save selected tracks as a named playlist,
add to an existing playlist, rename/delete it, or remove selected occurrences.
Saved lists keep their order and repeated occurrences. **Playlist order** restores
that order after another sort. Each repeated row has its own selection position.
Radio favorites and history remain in their separate Radio center.

## Persistence and source changes

`library.json` is stored beside `player.json` and `radio.json`; neither existing
file is migrated or reset. Versioned JSON stores stable library identities,
root snapshots, metadata, favorite references and playlist occurrences. Writes
are serialized through a flushed temporary file and atomic rename. An unreadable
or unknown-version original is preserved and library writes are disabled with a
visible error. Save failures remain visible and a later write can recover.

Windows uses recursive filesystem notifications with an 800 ms debounce. Audio
size and modification time avoid unnecessary metadata work. Sidecar covers are
revalidated separately and copied under content-versioned cache names, so adding,
replacing or removing them refreshes the displayed image. Embedded art missing
from the cache is read again. Android uses document-provider observers and
activity-resume invalidation hints. The shared owner checks those hints every
three seconds and rescans every minute as a fallback; startup, resume and explicit
Refresh also revalidate sources. This is not a guarantee that every provider
emits real-time notifications.

A source scan must complete successfully before its membership snapshot changes.
Permission loss, offline roots, provider loading/error cursors and scan-limit
errors retain the previous snapshot and show a source error. A successfully
removed file remains as unavailable metadata, preserving favorites and list
references. Removing a root never deletes music or queued audio. Restoring a
root/file and rescanning makes retained identities available again. Automatic
move/relink and duplicate tools are available in the separate
[collection milestone](collection-tools.md).

## Android access and storage

Android keeps real persisted **read** tree grants. Canonical document identities
deduplicate overlapping roots; locators remain provider URIs, not desktop paths.
On enqueue the backend proves the document belongs to a registered granted root
and streams only the selected audio into immutable app-private `library-audio`
files. A surviving overlapping grant can resolve an older locator. Version and
content names keep an already queued copy stable across source changes/removal.
Providers without modification-time evidence are read afresh. Copies remain
available for the persisted queue after process restart; they are retained until
the app's data is removed. This milestone does not garbage-collect queued copies.

Only grants newly acquired by this feature are released on source removal;
preexisting grants are preserved. No broad media/storage permission, source-file
write during indexing, account, upload or cloud catalog is involved. Explicit
[collection edits](collection-tools.md) separately request exact-document write
access; adding a library source never requests it. Embedded Android covers are
optional cache files and can be evicted by the OS.

The index supports at most 100,000 retained tracks, 64 sources, 500 playlists,
100,000 occurrences per list, and a 64 MiB JSON file. SAF traversal rejects
more than 100,000 entries, 25,000 audio documents or 32 directory levels per
root. An explicit Android audio copy is limited to 2 GiB. Each embedded or
sidecar cover is limited to 8 MiB; Android's art cache additionally stops growing
at 128 MiB. These bounds fail visibly instead of publishing truncated scans.
The underlying Symphonia ID3 parser can allocate metadata before the application
checks artwork size; the artwork limit is not a total parser-memory guarantee.

## Implementation and validation

- Shared model/storage/search: `lib/services/media_library.dart`.
- Windows scan and Android adapter: `lib/services/media_library_access.dart`.
- Native read-only tag/art probe: `native/audio_engine/src/metadata.rs`, separate
  `library_probe` API and generated FRB bindings; existing queue probe is unchanged.
- Android grants/provider/copy backend: `AndroidLibraryAccess.kt`, with the
  dedicated `crossamp/library` MethodChannel and `android_library.dart` adapter.
- Shared responsive route: `lib/ui/media_library_page.dart`; session owns its
  lifecycle and imports resolved rows through `PlayerController.importTracks`.

Targeted unit/widget tests cover data retention, corruption/save recovery,
concurrent scan/favorite changes, source recovery/overlap, search/facets,
incremental cover replacement/removal, repeated list order, small/phone/landscape
layouts, adapter failures and delayed copy → Stop. Rust tests use generated
ID3/APIC fixtures and isolate unsupported media and optional cache failures.

Run from the repository root:

```powershell
flutter test --no-pub --concurrency=1
flutter analyze --no-pub lib test integration_test tool/media_library_smoke.dart
./tests/run-media-library-smoke.ps1
./tests/run-android-library-proof.ps1
flutter build apk --debug --no-pub --target-platform android-arm64
```

The Windows smoke refuses an existing profile before application startup, creates
synthetic media under a fresh evidence directory, mutes playback, exercises the
real Release metadata bridge/audio owner, folder notifications, persistence,
queue/radio retention and actual route, then rebuilds the normal application.
The separate Android proof compiles the exact production SAF backend with a
disclosed test MethodChannel transport and a separate-UID DocumentsProvider;
it does not run the full Flutter/projectM app. Full app ARM64 compilation is a
separate check. Physical-phone provider/lifecycle acceptance, broad device
coverage, personal libraries and a large-library performance qualification are
outside this bounded implementation check. No release or deployment is included.

## Local validation — 2026-10-28

- 513 Flutter tests passed serially with a two-minute runner timeout; active
  application/test/smoke analysis passed. The first broad run passed 510 tests
  and timed out while creating an existing 513-file visualization fixture under
  concurrent build load. The final run had no concurrent project builds and
  changed no assertions or production limits.
- Rust metadata suite: 9 passed, 1 existing opt-in performance test ignored.
  Native formatting and generated FRB compilation passed.
- Android application JVM suite: 20 passed. The isolated real SAF suite passed
  11/11, including a fresh-process restart, real persisted read grants, canonical
  notifications, valid document aliases and byte-exact durable copies. Evidence:
  `build/android-library-proof/20261028-170157/result.json`.
- Muted Windows Release AOT passed real metadata/genre/year/cover extraction,
  shared PCM/spectrum, source file addition/removal notifications, queue/radio
  preservation, favorite/list restoration and actual library route open/close.
  Evidence: `build/m2-library-final-proof/report.json`. An earlier smoke's
  paused-state assertion was not reproduced in the two successful follow-ups;
  the final harness explicitly waits for the paused snapshot before rescanning.
- Normal Windows Release and Android ARM64 debug APK builds validate the complete
  application linkage separately from the isolated SAF transport harness.

The final maintenance scheduling correction lets long provider scans settle
instead of queuing another full refresh every minute. A fast real-async
regression spans multiple maintenance periods; default timings remain unchanged.
These are local checks. Hosted check status is reported separately in the PR;
the absence of hosted checks is not CI success. No physical phone, system chooser
UI acceptance, broad provider/device matrix or large-library timing is claimed.
