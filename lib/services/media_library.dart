// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'player_controller.dart';
import 'collection_models.dart';
import 'feature_rpc.dart';
export 'collection_models.dart';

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
      this.scanId,
      this.error});
  final String id, locator, title, artist, album, genre;
  final String? artworkPath, error;
  final String? scanId;
  String get nativeId => scanId ?? id;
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
        'scanId': scanId,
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
      scanId: j['scanId'] as String?,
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

enum LibraryView {
  tracks,
  artists,
  albums,
  genres,
  years,
  favorites,
  unavailable,
  duplicates
}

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
  final Map<String, ListeningStats> _stats = {};
  final List<ListeningRecord> _history = [];
  final Map<String, SmartPlaylist> _smartLists = {};
  final Map<String, String> _aliases = {};
  ListeningStats stats(String id) => _stats[id] ?? const ListeningStats();
  List<ListeningRecord> get history => List.unmodifiable(_history.reversed);
  List<SmartPlaylist> get smartLists => List.unmodifiable(_smartLists.values);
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
  int _snapshotRevision = 0;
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
        final collection = j['collection'] as Map?;
        final stats = <String, ListeningStats>{};
        final history = <ListeningRecord>[];
        final smart = <SmartPlaylist>[];
        final aliases = <String, String>{};
        if (collection != null) {
          if (collection['version'] != 1) {
            throw const FormatException('Unsupported collection version');
          }
          for (final entry in (collection['stats'] as Map).entries) {
            stats[entry.key as String] = ListeningStats.fromJson(
                Map<String, dynamic>.from(entry.value as Map));
          }
          history.addAll((collection['history'] as List).map((r) =>
              ListeningRecord.fromJson(Map<String, dynamic>.from(r as Map))));
          smart.addAll((collection['smartLists'] as List).map((r) =>
              SmartPlaylist.fromJson(Map<String, dynamic>.from(r as Map))));
          aliases.addAll(
              Map<String, String>.from(collection['aliases'] as Map? ?? {}));
        }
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
            tracks.any((t) => t.nativeId.isEmpty) ||
            tracks.map((t) => t.nativeId).toSet().length != tracks.length ||
            sources
                .any((s) => s.trackIds.any((id) => !trackIds.contains(id))) ||
            lists.any((l) => l.trackIds.any((id) => !trackIds.contains(id))) ||
            favorites.any((id) => !trackIds.contains(id)) ||
            stats.keys.any((id) => !trackIds.contains(id)) ||
            history.length > 2000 ||
            history.any((r) => !trackIds.contains(r.trackId)) ||
            smart.length > 100 ||
            smart.map((s) => s.id).toSet().length != smart.length ||
            aliases.length > maxTracks ||
            aliases.entries.any((e) =>
                trackIds.contains(e.key) || !trackIds.contains(e.value))) {
          throw const FormatException('Invalid library references');
        }
        _tracks.addEntries(tracks.map((t) => MapEntry(t.id, t)));
        _sources.addEntries(sources.map((s) => MapEntry(s.id, s)));
        _playlists.addEntries(lists.map((l) => MapEntry(l.id, l)));
        _favorites.addAll(favorites);
        _stats.addAll(stats);
        _history.addAll(history);
        _smartLists.addEntries(smart.map((s) => MapEntry(s.id, s)));
        _aliases.addAll(aliases);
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
          final oldByNative = {for (final t in _tracks.values) t.nativeId: t};
          for (final candidate in found) {
            // Existing locators retain their ID even when shared by roots.
            final old = oldByLocator[candidate.locator] ??
                oldByNative[candidate.nativeId];
            var actual = old == null || old.id == candidate.id
                ? candidate
                : LibraryTrack.fromJson({
                    ...candidate.toJson(),
                    'id': old.id,
                    'scanId': candidate.nativeId
                  });
            if (old == null &&
                (_aliases.containsKey(actual.id) ||
                    _tracks.containsKey(actual.id))) {
              actual = LibraryTrack.fromJson({
                ...actual.toJson(),
                'id': _id(),
                'scanId': candidate.nativeId
              });
            }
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
          final current = _sources[id]!;
          _sources[id] = LibrarySource(
              id: id,
              locator: source.locator,
              name: source.name,
              android: source.android,
              trackIds: current.trackIds,
              scannedAt: current.scannedAt,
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

  Future<void> setRating(String id, int rating) async {
    _requireWritable();
    if (!_tracks.containsKey(id) || rating < 0 || rating > 5) {
      throw const FormatException('Choose a track and a rating of 0–5.');
    }
    _stats[id] = stats(id).withRating(rating);
    await _save();
  }

  /// Called by the playback owner, never by scans, selection or enqueue alone.
  Future<void> recordListening(
      {required String trackId,
      required String occurrenceId,
      required String outcome,
      required DateTime startedAt,
      required DateTime endedAt,
      required int listenedMs}) async {
    await initialize();
    trackId = _aliases[trackId] ?? trackId;
    if (_disposed || !_writable || !_tracks.containsKey(trackId)) return;
    if (_history.any((r) =>
        r.trackId == trackId &&
        r.occurrenceId == occurrenceId &&
        r.startedAt.isAtSameMomentAs(startedAt) &&
        r.outcome == outcome)) {
      // A failed disk write may be retried after its in-memory update.
      await _save();
      return;
    }
    final record = ListeningRecord.fromJson(ListeningRecord(
            trackId: trackId,
            occurrenceId: occurrenceId,
            outcome: outcome,
            startedAt: startedAt,
            endedAt: endedAt,
            listenedMs: listenedMs)
        .toJson());
    final old = stats(trackId), duration = _tracks[trackId]!.durationMs;
    // A play needs actual listening: 30 seconds, or half a shorter known track.
    final threshold =
        duration > 0 ? min(30000, max(1000, duration ~/ 2)) : 30000;
    _stats[trackId] = ListeningStats(
        rating: old.rating,
        playCount: old.playCount +
            (outcome != 'started' && listenedMs >= threshold ? 1 : 0),
        skipCount: old.skipCount + (outcome == 'skipped' ? 1 : 0),
        listenedMs: old.listenedMs + (outcome == 'started' ? 0 : listenedMs),
        lastPlayed: old.lastPlayed == null || startedAt.isAfter(old.lastPlayed!)
            ? startedAt
            : old.lastPlayed);
    _history.add(record);
    if (_history.length > 2000) _history.removeRange(0, _history.length - 2000);
    await _save();
  }

  Future<String> saveSmartList(String name, List<SmartRule> rules,
      {String? id,
      bool matchAll = true,
      SmartOrder order = SmartOrder.title,
      int limit = 1000}) async {
    _requireWritable();
    if (id != null && !_smartLists.containsKey(id)) {
      throw StateError('This smart list no longer exists.');
    }
    if (id == null && _smartLists.length >= 100) {
      throw StateError('At most 100 smart lists are supported.');
    }
    final list = SmartPlaylist(
        id: id ?? _id(),
        name: name.trim(),
        rules: rules,
        matchAll: matchAll,
        order: order,
        limit: limit);
    list.validate();
    _smartLists[list.id] = list;
    await _save();
    return list.id;
  }

  Future<void> deleteSmartList(String id) async {
    _requireWritable();
    _smartLists.remove(id);
    await _save();
  }

  List<LibraryTrack> smartTracks(String id, {DateTime? now}) {
    final list = _smartLists[id];
    if (list == null) return [];
    final at = now ?? DateTime.now();
    bool matches(LibraryTrack t, SmartRule rule) {
      final s = stats(t.id);
      final Object? value = switch (rule.field) {
        SmartField.title => t.title,
        SmartField.artist => t.artist,
        SmartField.album => t.album,
        SmartField.genre => t.genre,
        SmartField.year => t.year,
        SmartField.rating => s.rating,
        SmartField.playCount => s.playCount,
        SmartField.skipCount => s.skipCount,
        SmartField.lastPlayedDays => s.lastPlayed == null
            ? null
            : max(0, at.difference(s.lastPlayed!).inDays),
        SmartField.favorite => isFavorite(t.id),
        SmartField.available => available(t)
      };
      if (rule.operator == SmartOperator.never) return value == null;
      if (value == null) return false;
      if (value is String) {
        final clean = value.toLowerCase(),
            wanted = rule.value.trim().toLowerCase();
        return rule.operator == SmartOperator.contains
            ? clean.contains(wanted)
            : clean == wanted;
      }
      if (value is bool) return value == (rule.value == 'true');
      final n = int.parse(rule.value);
      return switch (rule.operator) {
        SmartOperator.atLeast => (value as int) >= n,
        SmartOperator.atMost => (value as int) <= n,
        _ => value == n
      };
    }

    final result = _tracks.values
        .where((t) => list.matchAll
            ? list.rules.every((r) => matches(t, r))
            : list.rules.any((r) => matches(t, r)))
        .toList();
    result.sort((a, b) {
      final sa = stats(a.id), sb = stats(b.id);
      final c = switch (list.order) {
        SmartOrder.title =>
          a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        SmartOrder.rating => sb.rating.compareTo(sa.rating),
        SmartOrder.playCount => sb.playCount.compareTo(sa.playCount),
        SmartOrder.lastPlayed => (sb.lastPlayed?.millisecondsSinceEpoch ?? 0)
            .compareTo(sa.lastPlayed?.millisecondsSinceEpoch ?? 0)
      };
      return c == 0 ? a.id.compareTo(b.id) : c;
    });
    return result.take(list.limit).toList();
  }

  /// Suggestions based on matching title/artist and duration; never auto-delete.
  List<List<LibraryTrack>> duplicateGroups() {
    final buckets = <String, List<LibraryTrack>>{};
    String clean(String text) =>
        text.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
    for (final t in _tracks.values) {
      if (t.title.trim().isEmpty ||
          t.artist.trim().isEmpty ||
          t.durationMs <= 0) {
        continue;
      }
      buckets
          .putIfAbsent('${clean(t.title)}\u0000${clean(t.artist)}', () => [])
          .add(t);
    }
    final groups = <List<LibraryTrack>>[];
    for (final bucket in buckets.values) {
      bucket.sort((a, b) => a.durationMs.compareTo(b.durationMs));
      var group = <LibraryTrack>[];
      for (final t in bucket) {
        if (group.isNotEmpty && t.durationMs - group.first.durationMs > 2000) {
          if (group.length > 1) groups.add(group);
          group = [];
        }
        group.add(t);
      }
      if (group.length > 1) groups.add(group);
    }
    return groups;
  }

  /// Explicitly merge a scanned replacement into an unavailable stable identity.
  /// Queue occurrences retain the audio path already imported into the player.
  Future<void> relink(String missingId, String replacementId) async {
    _requireWritable();
    final missing = _tracks[missingId], replacement = _tracks[replacementId];
    if (missing == null ||
        replacement == null ||
        available(missing) ||
        !available(replacement) ||
        missingId == replacementId) {
      throw StateError(
          'Select an unavailable entry and an available scanned replacement.');
    }
    if (_aliases.length >= maxTracks && !_aliases.containsKey(replacementId)) {
      throw StateError('The retained relink identity limit has been reached.');
    }
    _tracks[missingId] = LibraryTrack.fromJson({
      ...replacement.toJson(),
      'id': missingId,
      'scanId': replacement.nativeId
    });
    _tracks.remove(replacementId);
    for (final alias in _aliases.entries.toList()) {
      if (alias.value == replacementId) _aliases[alias.key] = missingId;
    }
    _aliases[replacementId] = missingId;
    for (final source in _sources.values.toList()) {
      _sources[source.id] = LibrarySource(
          id: source.id,
          locator: source.locator,
          name: source.name,
          android: source.android,
          error: source.error,
          scannedAt: source.scannedAt,
          trackIds: source.trackIds
              .where((id) => id != missingId)
              .map((id) => id == replacementId ? missingId : id));
    }
    for (final list in _playlists.values.toList()) {
      _playlists[list.id] = LibraryPlaylist(
          id: list.id,
          name: list.name,
          trackIds:
              list.trackIds.map((id) => id == replacementId ? missingId : id));
    }
    if (_favorites.remove(replacementId)) _favorites.add(missingId);
    final a = stats(missingId), b = stats(replacementId);
    _stats[missingId] = ListeningStats(
        rating: a.rating == 0 ? b.rating : a.rating,
        playCount: a.playCount + b.playCount,
        skipCount: a.skipCount + b.skipCount,
        listenedMs: a.listenedMs + b.listenedMs,
        lastPlayed: a.lastPlayed == null
            ? b.lastPlayed
            : b.lastPlayed == null
                ? a.lastPlayed
                : a.lastPlayed!.isAfter(b.lastPlayed!)
                    ? a.lastPlayed
                    : b.lastPlayed);
    _stats.remove(replacementId);
    for (var i = 0; i < _history.length; i++) {
      final h = _history[i];
      if (h.trackId == replacementId) {
        _history[i] =
            ListeningRecord.fromJson({...h.toJson(), 'trackId': missingId});
      }
    }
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
      String? playlistId,
      String? smartListId}) {
    Iterable<LibraryTrack> result;
    if (smartListId != null) {
      result = smartTracks(smartListId);
    } else if (playlistId != null) {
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
    final duplicates = view == LibraryView.duplicates
        ? duplicateGroups().expand((g) => g).map((t) => t.id).toSet()
        : const <String>{};
    result = result.where((t) =>
        (view != LibraryView.favorites || _favorites.contains(t.id)) &&
        (view != LibraryView.unavailable || !available(t)) &&
        (view != LibraryView.duplicates || duplicates.contains(t.id)) &&
        (group == null || groupKey(t, view) == group) &&
        words.every((w) =>
            '${t.title}\n${t.artist}\n${t.album}\n${t.genre}\n${t.year ?? ''}\n${t.locator}'
                .toLowerCase()
                .contains(w)));
    final rows = result.toList();
    // Saved lists retain their user-defined order (including repeats) by default.
    if (smartListId == null &&
        (playlistId == null || sort != LibrarySort.recentlyAdded)) {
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
      result.add(TrackItem(
          path, t.title, t.durationMs, t.artist, t.album, true, t.id));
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
      'playlists': _playlists.values.map((l) => l.toJson()).toList(),
      'collection': {
        'version': 1,
        'stats': _stats.map((id, s) => MapEntry(id, s.toJson())),
        'history': _history.map((r) => r.toJson()).toList(),
        'smartLists': _smartLists.values.map((l) => l.toJson()).toList(),
        'aliases': _aliases
      }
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

  /// IPC snapshots contain collection data, never a writable storage handle.
  Map<String, dynamic> featureSnapshot({int? since}) =>
      since == _snapshotRevision
          ? {'revision': _snapshotRevision, 'unchanged': true}
          : {
              'revision': _snapshotRevision,
              'tracks': tracks.map((t) => t.toJson()).toList(),
              'sources': sources.map((s) => s.toJson()).toList(),
              'playlists': playlists.map((p) => p.toJson()).toList(),
              'favorites': favorites.toList(),
              'stats': _stats.map((id, s) => MapEntry(id, s.toJson())),
              'history': _history.map((r) => r.toJson()).toList(),
              'smartLists': smartLists.map((s) => s.toJson()).toList(),
              'scanning': scanning,
              'scannedCount': scannedCount,
              'storageError': storageError,
              'scanError': scanError,
            };

  void _notify() {
    _snapshotRevision++;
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

/// Uses the same query/rule/relink presentation models as the owner, with all
/// changes and source access sent to the owner. It never opens library.json,
/// starts a watcher, scans media, or resolves source files in the child engine.
class RemoteMediaLibrary extends MediaLibrary {
  RemoteMediaLibrary({required this.request, bool Function()? active})
      : super(storage: File(''), access: _RemoteLibraryAccess(), watch: false) {
    _poller = FeaturePoller(refresh: refresh, active: active);
  }
  final FeatureRequest request;
  late final FeaturePoller _poller;
  int _remoteRevision = -1;
  bool _closed = false;

  @override
  Future<void> initialize() => _poller.poll();
  Future<void> refresh() async {
    if (_closed) return;
    final snapshot = await request('snapshot', {'revision': _remoteRevision});
    _applySnapshot(snapshot);
  }

  void _applySnapshot(Map<String, dynamic> snapshot) {
    if (_closed || snapshot['unchanged'] == true) return;
    final revision = (snapshot['revision'] as num).toInt();
    if (revision < _remoteRevision) return;
    _remoteRevision = revision;
    void replace<T>(Map<String, T> target, String key,
        T Function(Map<String, dynamic>) decode, String Function(T) id) {
      final rows = (snapshot[key] as List)
          .map((v) => decode(Map<String, dynamic>.from(v as Map)));
      target
        ..clear()
        ..addEntries(rows.map((v) => MapEntry(id(v), v)));
    }

    replace(_tracks, 'tracks', LibraryTrack.fromJson, (t) => t.id);
    replace(_sources, 'sources', LibrarySource.fromJson, (s) => s.id);
    replace(_playlists, 'playlists', LibraryPlaylist.fromJson, (p) => p.id);
    replace(_smartLists, 'smartLists', SmartPlaylist.fromJson, (p) => p.id);
    _favorites
      ..clear()
      ..addAll((snapshot['favorites'] as List).cast<String>());
    _stats
      ..clear()
      ..addAll((snapshot['stats'] as Map).map((id, s) => MapEntry(id as String,
          ListeningStats.fromJson(Map<String, dynamic>.from(s as Map)))));
    _history
      ..clear()
      ..addAll((snapshot['history'] as List).map((v) =>
          ListeningRecord.fromJson(Map<String, dynamic>.from(v as Map))));
    scanning = snapshot['scanning'] == true;
    scannedCount = (snapshot['scannedCount'] as num).toInt();
    storageError = snapshot['storageError'] as String?;
    scanError = snapshot['scanError'] as String?;
    _notify();
  }

  Future<Map<String, dynamic>> _change(String operation,
      [Map<String, dynamic> arguments = const {}]) async {
    if (_closed) throw StateError('The media library component has closed.');
    final result = await request(operation, arguments);
    if (_closed) throw StateError('The media library component has closed.');
    _applySnapshot(result);
    return result;
  }

  @override
  Future<void> addSource(
      {required String locator,
      required String name,
      required bool android}) async {
    await _change(
        'addSource', {'locator': locator, 'name': name, 'android': android});
  }

  @override
  Future<void> removeSource(String id) async =>
      await _change('removeSource', {'id': id});
  @override
  Future<void> rescan({String? sourceId, bool force = false}) async =>
      await _change('rescan', {'sourceId': sourceId, 'force': force});
  @override
  Future<void> toggleFavorite(String id) async =>
      await _change('toggleFavorite', {'id': id});
  @override
  Future<void> setRating(String id, int rating) async =>
      await _change('setRating', {'id': id, 'rating': rating});
  @override
  Future<void> recordListening(
          {required String trackId,
          required String occurrenceId,
          required String outcome,
          required DateTime startedAt,
          required DateTime endedAt,
          required int listenedMs}) async =>
      await _change('recordListening', {
        'trackId': trackId,
        'occurrenceId': occurrenceId,
        'outcome': outcome,
        'startedAt': startedAt.toIso8601String(),
        'endedAt': endedAt.toIso8601String(),
        'listenedMs': listenedMs
      });
  @override
  Future<String> saveSmartList(String name, List<SmartRule> rules,
          {String? id,
          bool matchAll = true,
          SmartOrder order = SmartOrder.title,
          int limit = 1000}) async =>
      (await _change('saveSmartList', {
        'name': name,
        'rules': rules.map((r) => r.toJson()).toList(),
        'id': id,
        'matchAll': matchAll,
        'order': order.name,
        'limit': limit
      }))['result'] as String;
  @override
  Future<void> deleteSmartList(String id) async =>
      await _change('deleteSmartList', {'id': id});
  @override
  Future<void> relink(String missingId, String replacementId) async =>
      await _change(
          'relink', {'missingId': missingId, 'replacementId': replacementId});
  @override
  Future<String> savePlaylist(String name, Iterable<String> ids,
          {String? id}) async =>
      (await _change('savePlaylist',
          {'name': name, 'ids': ids.toList(), 'id': id}))['result'] as String;
  @override
  Future<void> deletePlaylist(String id) async =>
      await _change('deletePlaylist', {'id': id});
  @override
  Future<List<TrackItem>> prepareTracks(Iterable<String> ids) async =>
      ((await _change('prepareTracks', {'ids': ids.toList()}))['result']
              as List)
          .map((v) => TrackItem.fromJson(Map<String, dynamic>.from(v as Map)))
          .toList();
  @override
  Future<void> refreshOnResume() => refresh();
  @override
  Future<void> flush() async {}
  @override
  void dispose() {
    _closed = true;
    _poller.dispose();
    super.dispose();
  }
}

class _RemoteLibraryAccess extends MediaLibraryAccess {
  @override
  Future<List<LibraryTrack>> scan(
          LibrarySource source, Map<String, LibraryTrack> previous,
          {required bool force}) =>
      throw StateError('Source scans belong to the owner.');
  @override
  Future<String> resolve(LibraryTrack track) =>
      throw StateError('Source resolution belongs to the owner.');
}
