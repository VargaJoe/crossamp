import 'dart:io';

import 'package:cross_amp/services/library_metadata.dart';
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/media_library_access.dart';
import 'package:flutter_test/flutter_test.dart';

class CountingMetadata extends NativeLibraryMetadata {
  final calls = <String>[];
  @override
  Future<List<LibraryMetadataProbe>> probe(
      List<String> paths, Directory artworkDirectory) async {
    calls.addAll(paths);
    return paths
        .map((p) => LibraryMetadataProbe(
            path: p,
            title: 'Tagged',
            artist: 'Artist',
            genre: 'Jazz',
            year: 2026))
        .toList();
  }
}

void main() {
  test('Windows watcher invalidates an album directory moved out of its root',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('crossamp-library-watch-');
    final root = await Directory('${dir.path}/music').create();
    final album = await Directory('${root.path}/album').create();
    await File('${album.path}/track.mp3').writeAsBytes([1]);
    final access = WindowsMediaLibraryAccess(
        Directory('${root.path}/profile/library-artwork'),
        metadata: CountingMetadata());
    final source = LibrarySource(
        id: 'root', locator: root.path, name: 'Music', android: false);
    final changed =
        access.changes(source).first.timeout(const Duration(seconds: 8));
    try {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await album.rename('${dir.path}/moved-album');
      await changed;
      expect(await access.scan(source, {}, force: false), isEmpty);
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: !Platform.isWindows);
  test(
      'Windows folder scanner reuses unchanged metadata, detects additions/removals and keeps safe cover fallback',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('crossamp-library-access-');
    final metadata = CountingMetadata();
    final access = WindowsMediaLibraryAccess(Directory('${dir.path}/art'),
        metadata: metadata);
    final source = LibrarySource(
        id: 'root', locator: dir.path, name: 'Music', android: false);
    try {
      final song = File('${dir.path}/one.mp3');
      await song.writeAsBytes([1, 2, 3]);
      await File('${dir.path}/cover.png').writeAsBytes([1, 2]);
      final rows = await access.scan(source, {}, force: false);
      expect(rows.single.title, 'Tagged');
      expect(rows.single.artworkPath, contains('folder-'));
      expect(metadata.calls.length, 1);
      final saved = {for (final row in rows) row.id: row};
      final again = await access.scan(source, saved, force: false);
      expect(metadata.calls.length, 1);
      expect(again.single.id, rows.single.id);
      await File('${dir.path}/cover.png').writeAsBytes([3, 4]);
      final replaced = await access.scan(source, saved, force: false);
      expect(replaced.single.artworkPath, isNot(rows.single.artworkPath));
      expect(metadata.calls.length, 1);
      await File('${dir.path}/cover.png').delete();
      final uncovered = await access
          .scan(source, {replaced.single.id: replaced.single}, force: false);
      expect(uncovered.single.artworkPath, isNull);
      expect(metadata.calls.length, 1);
      await song.writeAsBytes([1, 2, 3, 4]);
      await access.scan(source, saved, force: false);
      expect(metadata.calls.length, 2);
      await File('${dir.path}/two.flac').writeAsBytes([1]);
      final added = await access.scan(source, saved, force: false);
      expect(added.length, 2);
      await song.delete();
      final removed = await access.scan(source, saved, force: true);
      expect(removed.length, 1);
      await expectLater(
          access.resolve(rows.single), throwsA(isA<FileSystemException>()));
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
