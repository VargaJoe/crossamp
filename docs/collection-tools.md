# Collection tools (unreleased)

Open **Media library...** on Windows or Android. Each track's collection menu
provides rating, listening history, file-tag/cover editing, or relinking when
unavailable. **New smart list** creates a persistent rule-based list. All new UI
is English. These features build on the existing library and playback owner.

## Ratings and listening

Ratings are 0 (unrated) through 5 and belong to CrossAmp; rating never writes a
media file. The playback owner records confirmed starts and terminal outcomes
(completed, skipped, stopped, changed, error, closed) for library-queued tracks.
Queue selection, importing, rescanning and metadata refresh do not count as
listening. Pauses, seek jumps, decoder seek wait and frozen positions do not add
listened time. Automatic transitions and repeated queue occurrences are tracked.
Automatic replay of the same occurrence is inferred from an end-to-start
position wrap; loops entirely between two snapshots cannot be reconstructed.

A play count requires 30 seconds of actual listening, or half a shorter known
track, with a minimum of one second. A manual departure records a skip even if
it also qualifies as a play. History retains the latest 2,000 events; cumulative
statistics remain. History recording uses explicit `TrackItem.libraryId`,
preserved through queue occurrences and restart. Android's immutable queued
audio-copy path is not a provider identity. Old queues without a library ID and
files opened directly outside the library do not acquire guessed history links.
Storage failures leave transport and polling operable. Up to 2,000 pending
records retry after recovery, favoring recent terminal outcomes; exceeding that
bound reports the number of discarded events.

Collection fields live in an optional versioned `collection` section of
`library.json`. Existing version-1 libraries load without resetting data. Ratings,
history, smart lists and relink aliases are separate from native tag snapshots,
so rescans cannot overwrite them. Corrupt/unknown schemas preserve the original
file and disable library writes. Saves remain serialized and atomic. Retried
listening writes are idempotent after an in-memory update and disk failure.

## Smart lists

Use 1–16 rules with **Match all rules** or **Match any rule**. Available fields:
title, artist, album, genre (contains/equals, case insensitive); year, rating,
play count and skip count (equals/at least/at most); whole days since last played
(at least/at most/never); favorite and availability (yes/no). A never-played entry
does not match a numeric last-played age. Sort by title, highest rating, most
played or most recently played, with a stable ID tie-break, and limit the result
to 1–100,000 tracks. Up to 100 named smart lists are supported.

Rules are evaluated from current tags/statistics/access when the list is read.
They use no AI, cloud or account. Select a smart list, use **Smart list actions**
to edit/delete it, and queue results using the existing three enqueue modes.
Search narrows the evaluated result without changing the saved rules.

## Relinking and duplicate suggestions

**Unavailable** shows retained entries without working source membership. Add
and scan the moved file's new folder/provider first, then choose **Relink
unavailable track** and select an available replacement. The old stable library
ID remains; source membership, favorites, playlist occurrences and history are
retargeted. Statistics merge; the original nonzero rating wins, otherwise the
replacement rating is used. Aliases preserve history from replacement IDs
already in the queue. An existing queue keeps its imported audio and locator;
enqueue the relinked track to use the new location. No file is moved or deleted.

**Possible duplicates** groups normalized matching title and artist with known
durations within two seconds. This is a suggestion based on tags, not a content
hash or proof of identical recordings. Locations are shown for comparison.
There is no automatic deduplication or destructive delete action.

## Editing the actual file

**Edit file tags and cover** changes title, artist, album, genre and year, and
keeps/replaces/removes embedded art. Choose JPEG/PNG artwork up to 8 MiB. Only
the explicit **Save tags to file** action starts writing. After success, a native
rescan refreshes the library; the queue retains its previously imported display
metadata. Existing folder.jpg/png or cover.jpg/png may still provide a displayed
cover after embedded art is removed.

The shared Rust writer uses Lofty for MP3, FLAC, WAV and Ogg/Vorbis. Unsupported
containers fail before modifying the source. It edits a staged sibling, verifies
the requested tags/art, checks encoded audio packets are unchanged, detects
source conflicts, and replaces the local original with Windows `ReplaceFileW`,
preserving original NTFS DACLs and alternate streams. Unrelated tags
and audio are retained; container/tag serialization can change. Read-only files,
busy-file restrictions, unsupported/malformed inputs and concurrent source
changes fail visibly.

On Android the existing library tree grant remains read-only. **Grant file
write access** opens the real system document picker for the exact source. The
returned document must identify that same canonical provider document, advertise
write capability and have an actual persisted read/write grant. A provider flag
alone is insufficient. Cancelling or choosing another file does not authorize
the write. No broad storage permission is requested.

Android stages a bounded work copy, invokes the same Rust writer through FRB,
and rechecks the provider source before committing. Provider writes are not
assumed atomic: a durable original and transaction marker support verified
rollback. A failed rollback/interrupted commit retains that original and blocks
new edits until the user explicitly chooses **Recover interrupted save** and
**Restore original**. Recovery overwrites the document with that retained
backup; it never silently writes on app startup. Existing queued audio copies
are immutable. Revoked access or a read-only provider remains usable for library
reading/playback where allowed, while file editing reports the limitation.

## Implementation and bounded validation

Shared model/rules: `collection_models.dart` and `media_library.dart`; playback
recorder: `collection_history.dart`, wired into `player_controller.dart` and
`player_session.dart`; editing service: `collection_file_editor.dart`; native
writer: `native/audio_engine/src/collection_edit.rs`; Android transactions and
permissions: `AndroidLibraryAccess.kt`. UI: `collection_dialogs.dart` and
`media_library_page.dart`.

Reproducers (run serially for substantial builds):

```powershell
flutter test --no-pub --concurrency=1 --timeout=2m
flutter analyze --no-pub lib test integration_test tool/collection_tools_smoke.dart
./tests/run-collection-tools-smoke.ps1
./tests/run-android-library-proof.ps1
flutter build apk --debug --no-pub --target-platform android-arm64
./android/gradlew.bat -p android :app:testDebugUnitTest --no-daemon
```

The Windows smoke requires a fresh isolated profile and generated sibling media,
mutes playback, exercises real FRB file writes, rescan, automatic completion,
manual skip, smart lists, duplicate suggestions, filesystem relink and restart,
then restores the normal Windows application build. It never selects personal
music. The separate-UID Android provider proof compiles the exact production
SAF Kotlin backend with disclosed test MethodChannel transport, including real
persisted grants, provider write failures, rollback and recovery. Full ARM64
application compilation separately validates production linkage. This is not a
physical-phone/system-picker acceptance run or a broad provider/device matrix.

Hosted check status is reported separately. No release, merge or deployment is
part of this milestone; frozen beta artifacts are preserved.

### Local validation — 2026-10-28

- Full Flutter suite: 548 passed serially with a two-minute runner timeout.
  After the last relink identity/membership/race corrections, all 21 affected
  collection/scanner/access regressions passed again. Active application/test/
  integration/smoke analysis is clean. New editor widgets also passed in small
  portrait and landscape layouts, with explicit-save and rescan behavior.
- Native file editor: 4 tests passed, exercising all four formats, unrelated
  tags and encoded audio preservation, cover round trips, byte-exact refusal
  of invalid inputs and actual NTFS alternate-stream/protected-DACL retention.
- Android production JVM suite: 20 passed. The first unqualified Gradle test
  command hit a preexisting external Flutter-plugin cross-drive path problem;
  the exact `:app:testDebugUnitTest` target above compiled and ran successfully.
- Real isolated SAF proof: 18 passed, including separate-UID persisted write
  grants, actual production chooser-intent MIME coverage, conflict, provider
  truncation/rollback, failed rollback and explicit recovery after process
  restart. Evidence: `build/android-library-proof/20261028-175932/result.json`.
  Compiled/final backend SHA-256:
  `d1588142b82efcfa7ed767cc2ae1048a5c17abd4460e0447e3c6f7d951731139`.
  The Flutter transport is a disclosed harness stub; this does not claim real
  system-picker interaction or full-app UI on the emulator.
- Muted Windows Release AOT passed real FRB tag/cover writes, metadata refresh,
  shared PCM/spectrum, automatic completion and manual skip, rating/smart-list
  persistence, duplicate suggestions, real filesystem relink and actual route.
  Evidence: `build/m4-collection-final-proof/report.json`. The normal Windows
  Release was rebuilt successfully afterward. Full Android ARM64 debug APK
  also built successfully with the final product code.

Independent review of product commit
`69b18fdbd02d5788a731eb481cc74be0bc4e0e85` found no remaining P1/P2 after
fixing history persistence blocking transport, relink identity/source/race
errors, Windows file-security preservation and Android chooser MIME filtering.
Lofty-related license evidence is pinned to checksum-verified crate revisions;
application notices were regenerated. Existing release qualification remains
separate. No physical phone, broad provider/device matrix, large-library timing
or long listening soak is claimed.
