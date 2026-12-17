// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'collection_file_editor.dart';
import 'feature_rpc.dart';
import 'media_library.dart';

/// Explicit file edits are executed against the owner's current track identity,
/// using its initialized native backend. Children never create a second writer.
class RemoteCollectionFileEditor extends CollectionFileEditor {
  RemoteCollectionFileEditor(this.request);
  final FeatureRequest request;

  @override
  Future<void> authorizeWrite(LibraryTrack track) async {
    await request('authorizeWrite',
        {'id': track.id, 'locator': track.locator, 'nativeId': track.nativeId});
  }

  @override
  Future<void> restoreWrite(LibraryTrack track) async {
    await request('restoreWrite',
        {'id': track.id, 'locator': track.locator, 'nativeId': track.nativeId});
  }

  @override
  Future<void> writeTags(
    LibraryTrack track, {
    required String title,
    required String artist,
    required String album,
    required String genre,
    int? year,
    String? artworkPath,
    bool removeArtwork = false,
  }) async {
    await request('writeTags', {
      'id': track.id,
      'locator': track.locator,
      'nativeId': track.nativeId,
      'title': title,
      'artist': artist,
      'album': album,
      'genre': genre,
      'year': year,
      'artworkPath': artworkPath,
      'removeArtwork': removeArtwork
    });
  }
}
