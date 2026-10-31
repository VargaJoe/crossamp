import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'player_controller.dart';

/// Library identities are independent of queue occurrences and file cache paths.
class LibraryTrack {
  const LibraryTrack(
      {required this.id,
      required this.locator,
      required this.title,
      this.artist = '',
      this.album = '',
      this.genre = '',
      this.year,
      this.durationMs = 0,
      this.artworkPath,
      this.size = 0,
      this.modifiedMs = 0,
      this.error});
  final String id, locator, title, artist, album, genre;
  final String? artworkPath, error;
  final int? year;
  final int durationMs, size, modifiedMs;
  Map<String, dynamic> toJson() => {
        'id': id,
        'locator': locator,
        'title': title,
        'artist': artist,
        'album': album,
        'genre': genre,
        'year': year,
        'durationMs': durationMs,
        'artworkPath': artworkPath,
        'size': size,
        'modifiedMs': modifiedMs,
        'error': error
      };
  factory LibraryTrack.fromJson(Map<String, dynamic> j) => LibraryTrack(
      id: j['id'] as String,
      locator: j['locator'] as String,
      title: j['title'] as String,
      artist: j['artist'] as String? ?? '',
      album: j['album'] as String? ?? '',
      genre: j['genre'] as String? ?? '',
      year: (j['year'] as num?)?.toInt(),
      durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
      artworkPath: j['artworkPath'] as String?,
      size: (j['size'] as num?)?.toInt() ?? 0,
      modifiedMs: (j['modifiedMs'] as num?)?.toInt() ?? 0,
      error: j['error'] as String?);
}

class LibrarySource {
  LibrarySource(
      {required this.id,
      required this.locator,
      required this.name,
      required this.android,
      Iterable<String> trackIds = const [],
      this.error,
      this.scannedAt})
      : trackIds = Set.unmodifiable(trackIds);
  final String id, locator, name;
  final bool android;
  final Set<String> trackIds;
  final String? error;
  final DateTime? scannedAt;
  Map<String, dynamic> toJson() => {
        'id': id,
        'locator': locator,
        'name': name,
        'android': android,
        'trackIds': trackIds.toList(),
        'error': error,
        'scannedAt': scannedAt?.toIso8601String()
      };
  factory LibrarySource.fromJson(Map<String, dynamic> j) => LibrarySource(
      id: j['id'] as String,
      locator: j['locator'] as String,
      name: j['name'] as String,
      android: j['android'] as bool,
      trackIds: (j['trackIds'] as List).cast<String>(),
      error: j['error'] as String?,
      scannedAt: DateTime.tryParse(j['scannedAt'] as String? ?? ''));
}

class LibraryPlaylist {
  LibraryPlaylist(
      {required this.id,
      required this.name,
      required Iterable<String> trackIds})
      : trackIds = List.unmodifiable(trackIds);
  final String id, name;
  final List<String> trackIds;
  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'trackIds': trackIds};
  factory LibraryPlaylist.fromJson(Map<String, dynamic> j) => LibraryPlaylist(
      id: j['id'] as String,
      name: j['name'] as String,
      trackIds: (j['trackIds'] as List).cast<String>());
}

/// A scan must be complete or throw. Partial results never mark files missing.
abstract class MediaLibraryAccess {
  Future<List<LibraryTrack>> scan(
      LibrarySource source, Map<String, LibraryTrack> previous,
      {required bool force});
  Future<String> resolve(LibraryTrack track);
  Future<void> release(LibrarySource source) async {}
  Stream<void> changes(LibrarySource source) => const Stream.empty();
  Future<int> revision() async => 0;
}

enum LibraryView { tracks, artists, albums, genres, years, favorites }

enum LibrarySort { title, artist, album, year, recentlyAdded }

class MediaLibrary extends ChangeNotifier {
  MediaLibrary(
      {required this.storage,
      required this.access,
      this.watch = true,
      this.maintenanceInterval = const Duration(seconds: 3),
      this.changeDebounce = const Duration(milliseconds: 800)});
  final File storage;
  final MediaLibraryAccess access;
  final bool watch;
  final Duration maintenanceInterval, changeDebounce;
  static const maxTracks = 100000, maxStorageBytes = 64 * 1024 * 1024;
  final Map<String, LibraryTrack> _tracks = {};
  final Map<String, LibrarySource> _sources = {};
  final Map<String, LibraryPlaylist> _playlists = {};
  final Set<String> _favorites = {};
  final List<StreamSubscription<void>> _subscriptions = [];
  List<LibraryTrack> get tracks => List.unmodifiable(_tracks.values);
  List<LibrarySource> get sources => List.unmodifiable(_sources.values);
  List<LibraryPlaylist> get playlists => List.unmodifiable(_playlists.values);
  Set<String> get favorites => Set.unmodifiable(_favorites);
  bool isFavorite(String id) => _favorites.contains(id);
  LibraryTrack? track(String id) => _tracks[id];
  bool _disposed = false, _writable = true, scanning = false;
  String? storageError, scanError;
  int scannedCount = 0;
  Future<void>? _initializing, _scanning;
  Future<void> _writeTail = Future.value();
  Timer? _debounce, _poll;
  int _revision = 0;
  bool _checkingRevision = false;
  final Set<String> _pendingScans = {};

  Future<void> initialize() => _initializing ??= _initialize();
  Future<void> _initialize() async {
    try {
      if (await storage.exists()) {
        if (await storage.length() > maxStorageBytes) {
          throw const FormatException('Library too large');
        }
        final j =
            jsonDecode(await storage.readAsString()) as Map<String, dynamic>;
        if (j['version'] != 1) {
          throw const FormatException('Unsupported library version');
        }
        final tracks = (j['tracks'] as List)
            .map((v) =>
                LibraryTrack.fromJson(Map<String, dynamic>.from(v as Map)))
            .toList();
        final sources = (j['sources'] as List)
            .map((v) =>
                LibrarySource.fromJson(Map<String, dynamic>.from(v as Map)))
            .toList();
        final lists = (j['playlists'] as List)
            .map((v) =>
                LibraryPlaylist.fromJson(Map<String, dynamic>.from(v as Map)))
            .toList();
        final favorites = (j['favorites'] as List).cast<String>();
        final trackIds = tracks.map((t) => t.id).toSet();
        if (tracks.length > maxTracks ||
            sources.length > 64 ||
            lists.length > 500 ||
            lists.any((l) =>
                l.trackIds.length > maxTracks ||
                l.name.trim().isEmpty ||
                l.name.length > 100) ||
            trackIds.length != tracks.length ||
            sources.map((s) => s.id).toSet().length != sources.length ||
            lists.map((l) => l.id).toSet().length != lists.length ||
            tracks.any((t) => t.id.isEmpty || t.locator.isEmpty) ||
            sources
                .any((s) => s.trackIds.any((id) => !trackIds.contains(id))) ||
            lists.any((l) => l.trackIds.any((id) => !trackIds.contains(id))) ||
            favorites.any((id) => !trackIds.contains(id))) {
          throw const FormatException('Invalid library references');
        }
        _tracks.addEntries(tracks.map((t) => MapEntry(t.id, t)));
        _sources.addEntries(sources.map((s) => MapEntry(s.id, s)));
        _playlists.addEntries(lists.map((l) => MapEntry(l.id, l)));
        _favorites.addAll(favorites);
      }
    } catch (e) {
      _writable = false;
      storageError =
          'The saved media library could not be read. The original file is preserved: $e';
    }
    if (_disposed) return;
    _startWatching();
    _notify();
    // Revalidate retained roots at startup, including revoked grants/offline disks.
    if (watch && _sources.isNotEmpty) {
      unawaited(rescan().catchError((Object _) {}));
    }
  }

  bool available(LibraryTrack t) =>
      t.error == null &&
      _sources.values.any((s) => s.error == null && s.trackIds.contains(t.id));
  bool get hasSources => _sources.isNotEmpty;
  static String _id() => List.generate(16,
          (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'))
      .join();
  void _requireWritable() {
    if (_disposed) throw StateError('The media library has closed.');
    if (!_writable) throw StateError(storageError!);
  }

  Future<void> addSource(
      {required String locator,
      required String name,
      required bool android}) async {
    await initialize();
    _requireWritable();
    if (locator.isEmpty || name.trim().isEmpty) {
      throw const FormatException('Choose a valid music source.');
    }
    if (_sources.values
        .any((s) => s.android == android && s.locator == locator)) {
      await rescan();
      return;
    }
    if (_sources.length >= 64) {
      throw StateError('At most 64 music sources are supported.');
    }
    final source = LibrarySource(
        id: _id(), locator: locator, name: name, android: android);
    _sources[source.id] = source;
    await _save();
    _startWatching();
    await rescan(sourceId: source.id);
  }

  Future<void> removeSource(String id) async {
    _requireWritable();
    final source = _sources[id];
    if (source == null) return;
    await access.release(source);
    if (_disposed) return;
    _sources.remove(id);
    // Retain metadata and list/favorite identities for unavailable entries.
    await _save();
    _startWatching();
  }

  Future<void> rescan({String? sourceId, bool force = false}) async {
    await initialize();
    if (!_writable || _disposed) return;
    _pendingScans.addAll(sourceId == null ? _sources.keys : [sourceId]);
    if (_scanning != null) {
      await _scanning;
      if (_pendingScans.isNotEmpty && !_disposed) await rescan(force: force);
      return;
    }
    _scanning = _scanPending(force);
    try {
      await _scanning;
    } finally {
      _scanning = null;
    }
  }

  Future<void> _scanPending(bool force) async {
    scanning = true;
    scanError = null;
    scannedCount = 0;
    _notify();
    try {
      while (_pendingScans.isNotEmpty && !_disposed) {
        final id = _pendingScans.first;
        _pendingScans.remove(id);
        final source = _sources[id];
        if (source == null) continue;
        try {
          final found = await access.scan(source, Map.unmodifiable(_tracks),
              force: force);
          if (_disposed || !_sources.containsKey(id)) continue;
          final unique = <String, LibraryTrack>{};
          final oldByLocator = {for (final t in _tracks.values) t.locator: t};
          for (final candidate in found) {
            // Existing locators retain their ID even when shared by roots.
            final old = oldByLocator[candidate.locator];
            final actual = old == null || old.id == candidate.id
                ? candidate
                : LibraryTrack.fromJson({...candidate.toJson(), 'id': old.id});
            unique[actual.id] = actual;
          }
          if ({..._tracks.keys, ...unique.keys}.length > maxTracks) {
            throw StateError('The library supports up to $maxTracks tracks.');
          }
          _tracks.addAll(unique);
          _sources[id] = LibrarySource(
              id: id,
              locator: source.locator,
              name: source.name,
              android: source.android,
              trackIds: unique.keys,
              scannedAt: DateTime.now());
          scannedCount += unique.length;
        } catch (e) {
          if (_disposed || !_sources.containsKey(id)) continue;
          _sources[id] = LibrarySource(
              id: id,
              locator: source.locator,
              name: source.name,
              android: source.android,
              trackIds: source.trackIds,
              scannedAt: source.scannedAt,
              error: '$e');
          scanError =
              'Some sources could not be scanned. Their saved entries are preserved.';
        }
        await _save();
      }
    } finally {
      scanning = false;
      _notify();
    }
  }

  Future<void> toggleFavorite(String id) async {
    _requireWritable();
    if (!_tracks.containsKey(id)) return;
    if (!_favorites.remove(id)) _favorites.add(id);
    await _save();
  }

  Future<String> savePlaylist(String name, Iterable<String> ids,
      {String? id}) async {
    _requireWritable();
    final clean = name.trim();
    if (clean.isEmpty ||
        clean.length > 100 ||
        clean.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const FormatException('Use a playlist name of 1–100 characters.');
    }
    final rows = ids.toList();
    if (rows.length > maxTracks || rows.any((id) => !_tracks.containsKey(id))) {
      throw const FormatException('Invalid playlist entries.');
    }
    if (id != null && !_playlists.containsKey(id)) {
      throw StateError('This playlist no longer exists.');
    }
    if (id == null && _playlists.length >= 500) {
      throw StateError('At most 500 saved playlists are supported.');
    }
    final key = id ?? _id();
    _playlists[key] = LibraryPlaylist(id: key, name: clean, trackIds: rows);
    await _save();
    return key;
  }

  Future<void> deletePlaylist(String id) async {
    _requireWritable();
    _playlists.remove(id);
    await _save();
  }

  List<LibraryTrack> query(
      {String search = '',
      LibraryView view = LibraryView.tracks,
      LibrarySort sort = LibrarySort.title,
      String? group,
      String? playlistId}) {
    Iterable<LibraryTrack> result;
    if (playlistId != null) {
      result = (_playlists[playlistId]?.trackIds ?? [])
          .map((id) => _tracks[id])
          .whereType<LibraryTrack>();
    } else {
      result = _tracks.values;
    }
    final words = search
        .toLowerCase()
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    result = result.where((t) =>
        (view != LibraryView.favorites || _favorites.contains(t.id)) &&
        (group == null || groupKey(t, view) == group) &&
        words.every((w) =>
            '${t.title}\n${t.artist}\n${t.album}\n${t.genre}\n${t.year ?? ''}\n${t.locator}'
                .toLowerCase()
                .contains(w)));
    final rows = result.toList();
    // Saved lists retain their user-defined order (including repeats) by default.
    if (playlistId == null || sort != LibrarySort.recentlyAdded) {
      int compare(LibraryTrack a, LibraryTrack b) => switch (sort) {
            LibrarySort.title =>
              a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            LibrarySort.artist =>
              a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
            LibrarySort.album =>
              a.album.toLowerCase().compareTo(b.album.toLowerCase()),
            LibrarySort.year => (a.year ?? 0).compareTo(b.year ?? 0),
            LibrarySort.recentlyAdded => 0,
          };
      if (sort != LibrarySort.recentlyAdded) {
        rows.sort((a, b) {
          final c = compare(a, b);
          return c != 0 ? c : a.id.compareTo(b.id);
        });
      }
    }
    return rows;
  }

  static String groupKey(LibraryTrack t, LibraryView view) => switch (view) {
        LibraryView.artists => t.artist.isEmpty ? 'Unknown artist' : t.artist,
        LibraryView.albums =>
          t.album.isEmpty ? 'Unknown album' : '${t.album}\n${t.artist}',
        LibraryView.genres => t.genre.isEmpty ? 'Unknown genre' : t.genre,
        LibraryView.years => t.year?.toString() ?? 'Unknown year',
        _ => '',
      };

  /// Resolve all selected files before changing the queue, so revoked SAF grants
  /// and missing files leave the current playback untouched.
  Future<List<TrackItem>> prepareTracks(Iterable<String> ids) async {
    final result = <TrackItem>[];
    for (final id in ids) {
      final t = _tracks[id];
      if (t == null || !available(t)) {
        throw StateError(
            'A selected track is unavailable. Rescan its source or restore access.');
      }
      final path = await access.resolve(t);
      if (_disposed) throw StateError('The media library has closed.');
      result
          .add(TrackItem(path, t.title, t.durationMs, t.artist, t.album, true));
    }
    if (result.isEmpty) throw StateError('Select at least one track.');
    return result;
  }

  void _startWatching() {
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    _poll?.cancel();
    if (!watch || _disposed || !_writable) return;
    for (final s in _sources.values) {
      _subscriptions.add(access.changes(s).listen((_) {
        _scheduleScan();
      }, onError: (Object e) {
        _scheduleScan();
      }));
    }
    // SAF providers may omit notifications; Windows watch handles can disappear
    // with removable disks. A bounded periodic rescan repairs either case.
    _poll = Timer.periodic(maintenanceInterval, (timer) async {
      // Let a slow provider scan finish. Timer ticks must not keep queuing
      // another full scan behind it; unread revisions survive until the next
      // tick after completion. Real watcher events may still request a rescan.
      if (_checkingRevision || _disposed || scanning) return;
      _checkingRevision = true;
      try {
        final revision = await access.revision();
        if (!_disposed && (revision != _revision || timer.tick % 20 == 0)) {
          _revision = revision;
          _scheduleScan();
        }
      } catch (_) {
        if (!_disposed) _scheduleScan();
      } finally {
        _checkingRevision = false;
      }
    });
  }

  void _scheduleScan() {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = Timer(
        changeDebounce, () => unawaited(rescan().catchError((Object _) {})));
  }

  Future<void> refreshOnResume() async {
    if (_disposed) return;
    final revision = await access.revision();
    if (_disposed) return;
    if (revision != _revision || _sources.isNotEmpty) {
      _revision = revision;
      await rescan();
    }
  }

  Future<void> _save() {
    _notify();
    if (!_writable || _disposed) return Future.value();
    final data = jsonEncode({
      'version': 1,
      'sources': _sources.values.map((s) => s.toJson()).toList(),
      'tracks': _tracks.values.map((t) => t.toJson()).toList(),
      'favorites': _favorites.toList(),
      'playlists': _playlists.values.map((l) => l.toJson()).toList()
    });
    final next = _writeTail.then((_) async {
      final temp = File('${storage.path}.tmp');
      try {
        if (utf8.encode(data).length > maxStorageBytes) {
          throw const FileSystemException('Library is too large to save.');
        }
        await storage.parent.create(recursive: true);
        await temp.writeAsString(data, flush: true);
        await temp.rename(storage.path);
        storageError = null;
      } catch (e) {
        storageError = 'Media library changes could not be saved: $e';
        rethrow;
      } finally {
        if (await temp.exists()) {
          try {
            await temp.delete();
          } catch (_) {}
        }
        _notify();
      }
    });
    // Keep subsequent writes usable after one failed write while returning that
    // failure to the caller that initiated it.
    _writeTail = next.catchError((Object _) {});
    return next;
  }

  Future<void> flush() => _writeTail;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _poll?.cancel();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}
