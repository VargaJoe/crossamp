// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/services.dart';

/// Read-only Android SAF catalog and durable, on-demand queue copies.
///
/// Roots contain `id` (persisted tree URI) and `name`. Scan rows contain `id`
/// (canonical document URI), `locator` (tree document URI), `name`, `title`,
/// `artist`, `album`, `genre`,
/// integer `year`, `durationMs`, `size`, `modifiedMs`, and optional
/// `artworkPath` (an app-owned, evictable cache file).
///
/// A scan is an authoritative complete snapshot. A revoked grant, unavailable
/// provider, partial cursor, or scan limit throws [PlatformException]; callers
/// must retain their previous snapshot. Missing tags use filename/empty fields.
/// Only [materialize] copies audio, into durable app storage. Root removal never
/// removes queued copies. `revision` is an invalidation hint, not proof of a
/// complete change feed; callers should also offer explicit Refresh.
class AndroidLibraryAccess {
  const AndroidLibraryAccess(
      {MethodChannel channel = const MethodChannel('crossamp/library')})
      : _channel = channel;

  final MethodChannel _channel;

  Future<Map<String, dynamic>?> pickRoot() async {
    final value = await _channel.invokeMethod<Map>('pickRoot');
    return value == null ? null : Map<String, dynamic>.from(value);
  }

  Future<List<Map<String, dynamic>>> listRoots() async {
    final value = await _channel.invokeListMethod<Map>('listRoots');
    if (value == null) {
      throw const FormatException('Android omitted the library roots');
    }
    return value.map(Map<String, dynamic>.from).toList();
  }

  Future<List<Map<String, dynamic>>> scan(String root) async {
    final value = await _channel.invokeListMethod<Map>('scan', {'root': root});
    if (value == null) {
      throw const FormatException('Android omitted the complete library scan');
    }
    return value.map(Map<String, dynamic>.from).toList();
  }

  Future<String> materialize(String locator) async {
    final path = await _channel
        .invokeMethod<String>('materialize', {'locator': locator});
    if (path == null || path.isEmpty) {
      throw const FormatException('Android omitted the durable audio copy');
    }
    return path;
  }

  Future<void> releaseRoot(String root) =>
      _channel.invokeMethod<void>('releaseRoot', {'root': root});

  Future<int> revision() async =>
      await _channel.invokeMethod<int>('revision') ?? 0;

  /// Explicit exact-document SAF chooser; existing read grants are insufficient.
  Future<void> authorizeWrite(String locator) async {
    final granted = await _channel
        .invokeMethod<bool>('authorizeWrite', {'locator': locator});
    if (granted != true) {
      throw PlatformException(
          code: 'library_write_cancelled',
          message: 'Write authorization was cancelled.');
    }
  }

  Future<Map<String, dynamic>> prepareWrite(String locator) async {
    final value =
        await _channel.invokeMethod<Map>('prepareWrite', {'locator': locator});
    if (value == null) {
      throw const FormatException('Android omitted the edit transaction');
    }
    final transaction = Map<String, dynamic>.from(value);
    if (transaction['token'] is! String || transaction['path'] is! String) {
      throw const FormatException(
          'Android returned an invalid edit transaction');
    }
    return transaction;
  }

  Future<void> commitWrite(String token) =>
      _channel.invokeMethod<void>('commitWrite', {'token': token});
  Future<void> discardWrite(String token) =>
      _channel.invokeMethod<void>('discardWrite', {'token': token});

  /// Explicit recovery after a process interruption/provider rollback failure.
  Future<void> restoreWrite(String locator) =>
      _channel.invokeMethod<void>('restoreWrite', {'locator': locator});
}
