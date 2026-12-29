// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'media_library.dart';
import 'player_controller.dart';

// Queue paths include occurrence IDs. Library IDs may themselves encode paths.
// Neither identity leaves the source device.
typedef _Selection = ({String? libraryId, String path});

/// One catalog per sharing grant. Only IDs issued by browse can be resolved.
class DeviceCatalog {
  DeviceCatalog({required this.player, required this.library});
  final PlayerController player;
  final Future<MediaLibrary> Function()? library;
  static const pageSize = 40;
  final _random = Random.secure();
  final _selections = <String, _Selection>{};
  final _ids = <_Selection, String>{};
  int _generation = 0;

  void clear() {
    _generation++;
    _selections.clear();
    _ids.clear();
  }

  String _issue(_Selection selection) {
    final existing = _ids[selection];
    if (existing != null) {
      _selections.remove(existing);
      _selections[existing] = selection;
      return existing;
    }
    // Bound session memory even as sources and queue occurrences change.
    if (_selections.length >= 4096) {
      _ids.remove(_selections.remove(_selections.keys.first));
    }
    final id = List.generate(
            16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
    _ids[selection] = id;
    _selections[id] = selection;
    return id;
  }

  static bool localAudio(String path) =>
      p.isAbsolute(path) &&
      !isKaraokeAsset(path) &&
      !path.startsWith(r'\\') &&
      !path.startsWith('//') &&
      !path.contains('\x00') &&
      PlayerController.extensions.contains(p.extension(path).toLowerCase());

  static bool isKaraokeAsset(String path) =>
      RegExp(r'(^|/)karaoke/(packages|takes)/', caseSensitive: false)
          .hasMatch(p.normalize(path).replaceAll('\\', '/'));

  // Imported playlists can place a path or URL in a display field. Search
  // exactly the text we return so queries cannot probe hidden locators.
  static final _location = RegExp(r'\\|:/|//|(?:^|\s)/\S');
  static String display(String value, {int limit = 1024}) {
    if (value.length > 1024 || _location.hasMatch(value)) return '';
    return value.length > limit
        ? String.fromCharCodes(value.runes.take(limit))
        : value.trim();
  }

  Future<Map<String, dynamic>> browse(Map<String, dynamic> args) async {
    final generation = _generation;
    final source = args['source'];
    final query = args['query'] ?? '';
    final offset = args['offset'] ?? 0;
    if ((source != 'queue' && source != 'library') ||
        query is! String ||
        query.length > 256 ||
        offset is! int ||
        offset < 0) {
      throw const FormatException('Invalid catalog request.');
    }
    final terms = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toSet();
    var total = 0;
    final items = <Map<String, dynamic>>[];
    void consider(_Selection key, String title, String artist, String album,
        int durationMs) {
      final inPage = total >= offset && items.length < pageSize;
      if (terms.isEmpty && !inPage) {
        total++;
        return;
      }
      title = display(title);
      if (title.isEmpty) title = 'Untitled';
      artist = display(artist);
      album = display(album);
      if (terms.isNotEmpty) {
        final text = '$title\n$artist\n$album'.toLowerCase();
        if (!terms.every(text.contains)) return;
      }
      total++;
      if (inPage) {
        items.add({
          'id': _issue(key),
          'title': title,
          'artist': artist,
          'album': album,
          'durationMs': durationMs.clamp(0, 9000000000000),
        });
      }
    }

    if (source == 'queue') {
      for (final t in player.tracks) {
        if (t.source.isRemote || !localAudio(t.locator)) continue;
        consider((libraryId: null, path: t.path), t.title, t.artist, t.album,
            t.durationMs);
      }
    } else {
      final media = await library?.call();
      if (generation != _generation) throw StateError('Sharing ended.');
      if (media != null) {
        for (final t in media.tracks) {
          if (!media.available(t) ||
              !(localAudio(t.locator) || t.locator.startsWith('content://'))) {
            continue;
          }
          consider((libraryId: t.id, path: t.locator), t.title, t.artist,
              t.album, t.durationMs);
        }
      }
    }
    return {'items': items, 'total': total};
  }

  Future<TrackItem> resolve(String id) async {
    final selection = _selections[id];
    Never unavailable() => throw StateError('Shared track unavailable.');
    if (selection == null) unavailable();
    final libraryId = selection.libraryId;
    final TrackItem item;
    final bool Function() current;
    if (libraryId == null) {
      final queued =
          player.tracks.where((t) => t.path == selection.path).firstOrNull;
      if (queued == null) unavailable();
      item = queued;
      // Playback polling may replace the metadata object during a file check.
      // The occurrence path includes both its queue identity and its source.
      current = () => player.tracks.any((t) => t.path == selection.path);
    } else {
      final media = await library!.call();
      current = () {
        final track = media.track(libraryId);
        return track != null &&
            track.locator == selection.path &&
            media.available(track);
      };
      if (_selections[id] != selection || !current()) unavailable();
      try {
        // The existing SAF resolver rechecks the tree grant and materializes
        // just this document on the source device.
        item = (await media.prepareTracks([libraryId])).single;
      } catch (_) {
        unavailable();
      }
    }
    if (item.source.isRemote ||
        !localAudio(item.locator) ||
        await FileSystemEntity.type(item.locator, followLinks: false) !=
            FileSystemEntityType.file ||
        _selections[id] != selection ||
        !current()) {
      unavailable();
    }
    return item;
  }
}
