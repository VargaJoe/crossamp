// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:io';

import '../src/rust/api/player.dart' as native;
import 'android_library.dart';
import 'media_library.dart';

typedef CollectionTagWriter = Future<void> Function({
  required String path,
  required String title,
  required String artist,
  required String album,
  required String genre,
  int? year,
  String? artworkPath,
  required bool removeArtwork,
});

/// Edits the actual library source only after an explicit application action.
/// Android queue copies are never source locators and never enter this service.
class CollectionFileEditor {
  CollectionFileEditor({
    AndroidLibraryAccess androidAccess = const AndroidLibraryAccess(),
    bool? isAndroid,
    bool? isWindows,
    CollectionTagWriter? writer,
  })  : _android = androidAccess,
        _isAndroid = isAndroid ?? Platform.isAndroid,
        _isWindows = isWindows ?? Platform.isWindows,
        _writer = writer ?? native.libraryWriteTags;

  final AndroidLibraryAccess _android;
  final bool _isAndroid, _isWindows;
  final CollectionTagWriter _writer;

  Future<void> authorizeWrite(LibraryTrack track) async {
    if (_isAndroid) {
      _requireDocument(track.locator);
      await _android.authorizeWrite(track.locator);
    } else if (!_isWindows) {
      throw UnsupportedError('File tag editing supports Windows and Android.');
    }
  }

  Future<void> restoreWrite(LibraryTrack track) async {
    if (!_isAndroid) {
      throw UnsupportedError('Provider recovery requires Android.');
    }
    _requireDocument(track.locator);
    await _android.restoreWrite(track.locator);
  }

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
    if (year != null && (year < 1 || year > 9999)) {
      throw ArgumentError('Year must be between 1 and 9999.');
    }
    if (artworkPath != null && removeArtwork) {
      throw ArgumentError('Choose replacement artwork or remove artwork.');
    }
    if (!_isWindows && !_isAndroid) {
      throw UnsupportedError('File tag editing supports Windows and Android.');
    }
    String? token;
    var path = track.locator;
    if (_isAndroid) {
      _requireDocument(path);
      final transaction = await _android.prepareWrite(path);
      token = transaction['token'] as String;
      path = transaction['path'] as String;
    } else if (Uri.tryParse(path)?.scheme == 'content') {
      throw ArgumentError('This source requires Android SAF.');
    }
    try {
      await _writer(
          path: path,
          title: title,
          artist: artist,
          album: album,
          genre: genre,
          year: year,
          artworkPath: artworkPath,
          removeArtwork: removeArtwork);
      if (token != null) await _android.commitWrite(token);
    } finally {
      if (token != null) {
        // A provider transaction marked as requiring recovery retains its
        // durable original. Cleanup cannot mask the original write error.
        try {
          await _android.discardWrite(token);
        } catch (_) {}
      }
    }
  }

  static void _requireDocument(String locator) {
    if (Uri.tryParse(locator)?.scheme != 'content') {
      throw ArgumentError('Choose the library document, not a queue copy.');
    }
  }
}
