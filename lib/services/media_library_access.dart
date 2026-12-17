// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'android_library.dart';
import 'library_metadata.dart';
import 'media_library.dart';
import 'player_controller.dart';

String libraryLocatorId(String locator) =>
    base64Url.encode(utf8.encode(locator));

class WindowsMediaLibraryAccess extends MediaLibraryAccess {
  WindowsMediaLibraryAccess(this.artworkDirectory,
      {NativeLibraryMetadata? metadata})
      : metadata = metadata ?? NativeLibraryMetadata();
  final Directory artworkDirectory;
  final NativeLibraryMetadata metadata;

  @override
  Future<List<LibraryTrack>> scan(
      LibrarySource source, Map<String, LibraryTrack> previous,
      {required bool force}) async {
    if (source.android) throw StateError('This source requires Android SAF.');
    final root = Directory(source.locator);
    if (!await root.exists()) {
      throw const FileSystemException('Music folder is unavailable.');
    }
    final files = <File>[];
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File &&
          PlayerController.extensions
              .contains(p.extension(entity.path).toLowerCase())) {
        files.add(entity);
        if (files.length > MediaLibrary.maxTracks) {
          throw StateError('Music source exceeds the library track limit.');
        }
      }
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    final byLocator = {for (final t in previous.values) _key(t.locator): t};
    final results = <LibraryTrack>[];
    final changed = <String>[];
    final stats = <String, FileStat>{};
    final covers = <String, Future<String?>>{};
    Future<String?> cover(String file) =>
        covers.putIfAbsent(p.dirname(file), () => _folderArtwork(file));
    for (final file in files) {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) {
        throw FileSystemException('File changed during scan', file.path);
      }
      final key = _key(file.path);
      final old = byLocator[key];
      if (!force &&
          old != null &&
          old.size == stat.size &&
          old.modifiedMs == stat.modified.millisecondsSinceEpoch &&
          old.error == null) {
        var artwork = old.artworkPath;
        if (artwork == null || p.basename(artwork).startsWith('folder-')) {
          artwork = await cover(file.path);
        } else if (!await File(artwork).exists()) {
          // Evicted embedded art needs another native read.
          changed.add(file.path);
          stats[file.path] = stat;
          continue;
        }
        results.add(
            LibraryTrack.fromJson({...old.toJson(), 'artworkPath': artwork}));
      } else {
        changed.add(file.path);
        stats[file.path] = stat;
      }
    }
    for (var offset = 0; offset < changed.length; offset += 32) {
      final batch = changed.skip(offset).take(32).toList();
      final probed = await metadata.probe(batch, artworkDirectory);
      if (probed.length != batch.length) {
        throw StateError('Metadata scan returned an incomplete batch.');
      }
      for (var i = 0; i < batch.length; i++) {
        final file = batch[i], probe = probed[i], stat = stats[file]!;
        if (probe.path != file) {
          throw StateError('Metadata scan returned a different file.');
        }
        final old = byLocator[_key(file)];
        var artwork = probe.artworkPath;
        artwork ??= await cover(file);
        results.add(LibraryTrack(
            id: old?.id ?? libraryLocatorId(_key(file)),
            scanId: libraryLocatorId(_key(file)),
            locator: file,
            title: probe.title.isEmpty
                ? p.basenameWithoutExtension(file)
                : probe.title,
            artist: probe.artist,
            album: probe.album,
            genre: probe.genre,
            year: probe.year,
            durationMs: probe.durationMs,
            artworkPath: artwork,
            size: stat.size,
            modifiedMs: stat.modified.millisecondsSinceEpoch,
            error: probe.error));
      }
    }
    return results;
  }

  String _key(String locator) => p.normalize(p.absolute(locator)).toLowerCase();
  Future<String?> _folderArtwork(String audio) async {
    // Snapshot sidecar covers under content-versioned names, so Flutter's image
    // cache observes a replacement even when the original filename is unchanged.
    for (final name in ['cover.jpg', 'cover.png', 'folder.jpg', 'folder.png']) {
      final file = File(p.join(p.dirname(audio), name));
      try {
        if (!await file.exists() || await file.length() > 8 * 1024 * 1024) {
          continue;
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > 8 * 1024 * 1024) continue;
        var a = 0x811c9dc5, b = 0x9e3779b9;
        for (final byte in bytes) {
          a = ((a ^ byte) * 0x01000193) & 0xffffffff;
          b = ((b ^ byte) * 0x85ebca6b) & 0xffffffff;
        }
        final target = File(p.join(artworkDirectory.path,
            'folder-${a.toRadixString(16)}-${b.toRadixString(16)}-${bytes.length}${p.extension(name)}'));
        if (!await target.exists()) {
          await artworkDirectory.create(recursive: true);
          final temporary = File('${target.path}.tmp');
          try {
            await temporary.writeAsBytes(bytes, flush: true);
            await temporary.rename(target.path);
          } finally {
            if (await temporary.exists()) await temporary.delete();
          }
        }
        return target.path;
      } on FileSystemException {
        /* A cover is optional; media stays playable. */
      }
    }
    return null;
  }

  @override
  Future<String> resolve(LibraryTrack track) async {
    if (!await File(track.locator).exists()) {
      throw const FileSystemException(
          'Music file is unavailable. Rescan its source.');
    }
    return track.locator;
  }

  @override
  Stream<void> changes(LibrarySource source) async* {
    if (source.android) return;
    try {
      await for (final event
          in Directory(source.locator).watch(recursive: true)) {
        final paths = [
          event.path,
          if (event is FileSystemMoveEvent && event.destination != null)
            event.destination!
        ].where((file) {
          final key = _key(file), art = _key(artworkDirectory.path);
          if (key == art || p.isWithin(art, key)) return false;
          return !(p.dirname(key) == _key(artworkDirectory.parent.path) &&
              const {
                'library.json',
                'library.json.tmp',
                'player.json',
                'player.json.tmp',
                'radio.json',
                'radio.json.tmp'
              }.contains(p.basename(key)));
        }).toList();
        if (!paths.any((file) =>
            PlayerController.extensions
                .contains(p.extension(file).toLowerCase()) ||
            ['cover.jpg', 'cover.png', 'folder.jpg', 'folder.png']
                .contains(p.basename(file).toLowerCase()) ||
            event.isDirectory ||
            event is FileSystemDeleteEvent ||
            event is FileSystemMoveEvent)) {
          continue;
        }
        yield null;
      }
    } on FileSystemException {
      yield null;
    }
  }
}

class SafMediaLibraryAccess extends MediaLibraryAccess {
  SafMediaLibraryAccess({AndroidLibraryAccess? platform})
      : platform = platform ?? AndroidLibraryAccess();
  final AndroidLibraryAccess platform;
  @override
  Future<List<LibraryTrack>> scan(
      LibrarySource source, Map<String, LibraryTrack> previous,
      {required bool force}) async {
    if (!source.android) {
      throw StateError('Choose this music folder again using Android SAF.');
    }
    final rows = await platform.scan(source.locator);
    return rows.map((row) {
      final locator = row['locator'] as String;
      final year = (row['year'] as num?)?.toInt();
      return LibraryTrack(
          id: libraryLocatorId(row['id'] as String? ?? locator),
          locator: locator,
          title:
              row['title'] as String? ?? row['name'] as String? ?? 'Untitled',
          artist: row['artist'] as String? ?? '',
          album: row['album'] as String? ?? '',
          genre: row['genre'] as String? ?? '',
          year: year != null && year > 0 ? year : null,
          durationMs: (row['durationMs'] as num?)?.toInt() ?? 0,
          artworkPath: row['artworkPath'] as String?,
          size: (row['size'] as num?)?.toInt() ?? 0,
          modifiedMs: (row['modifiedMs'] as num?)?.toInt() ?? 0,
          error: row['error'] as String?);
    }).toList();
  }

  @override
  Future<String> resolve(LibraryTrack track) =>
      platform.materialize(track.locator);
  @override
  Future<void> release(LibrarySource source) =>
      platform.releaseRoot(source.locator);
  @override
  Future<int> revision() => platform.revision();
}
