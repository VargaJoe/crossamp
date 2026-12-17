# Playlist document formats

These are the shared codec's document rules. Windows file-dialog workflow is
in [classic workflow](classic-workflow.md); Android's system-picker wrapper and
managed-copy/export behavior are in [phone proof](android-phone-proof.md).
Retaining a remote row in an imported document does not enable Android remote
playback, which remains unavailable in the current candidate.

`lib/services/playlist_codec.dart` reads and writes local `.m3u`, `.m3u8` and
Winamp PLS version 2 documents. `PlaylistCodec.read(File)` returns the complete
ordered list of `TrackItem`s or throws a `FormatException` / I/O exception.
`encode(tracks, destinationPath: path)` returns bytes; the caller owns file
replacement and queue mutation. Duplicate occurrences remain separate entries.

M3U8 uses strict UTF-8. M3U and PLS try strict UTF-8 first; legacy files fall back
to Windows-1250 by default, preserving Hungarian `ő` / `ű`. Callers can choose
`legacyEncoding: PlaylistLegacyEncoding.windows1252` for Western European ANSI
files. ANSI has no reliable automatic code-page identification. UTF-8 BOMs are
accepted. M3U8 export is UTF-8 with a BOM; classic M3U and PLS export use the
selected ANSI code page without a BOM. The default Windows-1250 preserves
Hungarian titles. Characters that cannot be encoded cause an explicit **Save as
M3U8** error, never question-mark substitution. UTF-16 is rejected with an
instruction to save as UTF-8 M3U8. Prefer M3U8 when sharing Unicode playlists.

Paths resolve against the playlist's directory without checking existence or
probing media. Windows drive, UNC, root-relative and relative paths and local
`file:` URIs are supported. Export uses relative paths on the same filesystem
root and absolute paths across drives or UNC roots. Relative track identities
must be resolved before exporting. Paths and titles cannot inject extra lines.

URLs pass through the same `MediaSource.remote` validation as Add stream.
Explicit negative `#EXTINF` / PLS `Length` means live; explicit zero means finite
media with unknown duration; positive seconds mean finite media. Without a
duration hint, a direct audio suffix means finite HTTP media and an opaque URL
means live. Live export always writes `-1`; unknown finite export writes `0`.
These are portable duration hints, although another player may interpret zero
or an unknown URL differently. All exports use whole seconds rounded to the
nearest second for classic Winamp interoperability; imports also understand
fractional seconds. Local sources
remain local regardless of their duration hint. Artist and album metadata are
not separate standard fields and are not exported.

An M3U8 with `#EXT-X-` tags is an HLS manifest, not an editable playlist document;
import rejects it with **Add stream** advice. An ordinary Unicode M3U8 without
HLS tags is valid. A remote `.m3u8` URL inside a document is retained as one
stream source. Other nested playlist documents are rejected. Import makes no
network requests and never recursively expands a playlist.

The default limits are 8 MiB, 10,000 entries and bounded single-line fields.
Malformed EXTINF, orphan PLS fields, duplicate PLS keys, missing entry numbers,
entry-count mismatches, invalid URLs and injected control characters fail the
whole document before the caller receives items. Empty ordinary M3U and PLS
with zero entries are valid; the caller decides whether an empty import replaces
its queue. Optional vendor comments and PLS metadata are ignored.

Fixtures under `test/fixtures/playlists` cover Hungarian titles, mixed
local/HTTP/live entries, out-of-order PLS keys and an HLS manifest. The legacy
fixture is genuinely Windows-1250 encoded. Run:

```powershell
flutter test --no-pub test/playlist_codec_test.dart
```
