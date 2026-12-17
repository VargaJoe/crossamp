// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:io';

import '../src/rust/api/player.dart' as native;

/// Metadata read independently of the active player and its queue.
class LibraryMetadataProbe {
  const LibraryMetadataProbe({
    required this.path,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.genre = '',
    this.year,
    this.durationMs = 0,
    this.artworkPath,
    this.error,
  });

  final String path, title, artist, album, genre;
  final int? year;
  final int durationMs;
  final String? artworkPath, error;
}

class NativeLibraryMetadata {
  const NativeLibraryMetadata();

  Future<List<LibraryMetadataProbe>> probe(
    List<String> paths,
    Directory artworkDirectory,
  ) async {
    if (paths.isEmpty) return const [];
    final items = await native.libraryProbe(
      paths: paths,
      artworkDirectory: artworkDirectory.path,
    );
    return items
        .map((item) => LibraryMetadataProbe(
              path: item.path,
              title: item.title,
              artist: item.artist,
              album: item.album,
              genre: item.genre,
              year: item.year,
              durationMs: item.durationMs.toInt(),
              artworkPath: item.artworkPath,
              error: item.error,
            ))
        .toList(growable: false);
  }
}
