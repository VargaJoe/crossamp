// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

part of 'device_link_player.dart';

/// Catalog access requires a separate, local opt-in for each controller.
class DeviceMusic {
  DeviceMusic(this._bridge);
  final DeviceLinkPlayer _bridge;
  final _catalogs = <DevicePeer, DeviceCatalog>{};
  final _departures = <DevicePeer, ({String id, String path})>{};
  final _host = DeviceStreamHost();
  final _client = DeviceStreamClient();
  final _previews = <DevicePeer, Map<String, Map<String, dynamic>>>{};
  List<String> _playlist = [];
  bool sharing(DevicePeer peer) => _catalogs.containsKey(peer);

  void share(DevicePeer peer, bool enable) {
    if (!_bridge._has(peer) ||
        peer.localController ||
        !peer.permissions.contains(DeviceLinkPermission.share)) {
      throw StateError('Only a paired player can share music.');
    }
    if (enable) {
      _catalogs.putIfAbsent(
          peer,
          () =>
              DeviceCatalog(player: _bridge.player, library: _bridge.library));
    } else {
      _catalogs.remove(peer)?.clear();
      prune();
    }
  }

  void prune() {
    final peers = _bridge.link.peers;
    _catalogs.removeWhere((peer, catalog) {
      if (peers.contains(peer)) return false;
      catalog.clear();
      return true;
    });
    _departures.removeWhere((peer, _) => !sharing(peer));
    _previews.removeWhere((peer, _) => !peers.contains(peer));
    _host.revokeMissing(_catalogs.keys.toList());
    _client.revokeMissing(peers);
  }

  Future<Map<String, dynamic>> serve(DevicePeer peer, String op,
      Map<String, dynamic> args, bool Function() accepts) async {
    final catalog = _catalogs[peer];
    if (catalog == null) throw StateError('Sharing is disabled.');
    bool valid() => accepts() && identical(catalog, _catalogs[peer]);
    if (op == 'catalog') {
      final result = await catalog.browse(args);
      if (!valid()) throw StateError('Sharing ended.');
      return result;
    }
    if (op == 'stream.read') return _host.read(peer, args);
    final current = args['current'] == true;
    final player = _bridge.player;
    final item = current
        ? player.tracks[player.currentIndex]
        : await catalog.resolve(args['id'] as String);
    if (item.source.isRemote ||
        !DeviceCatalog.localAudio(item.locator) ||
        await FileSystemEntity.type(item.locator, followLinks: false) !=
            FileSystemEntityType.file ||
        !valid()) {
      throw StateError('Local file unavailable.');
    }
    final manifest = await _host.publish(peer, File(item.locator));
    if (!valid()) throw StateError('Sharing ended.');
    if (current) {
      _departures[peer] = (id: manifest['id'] as String, path: item.path);
    }
    return {
      ...manifest,
      'title': DeviceCatalog.display(item.title),
      'artist': DeviceCatalog.display(item.artist),
      'album': DeviceCatalog.display(item.album)
    };
  }

  Future<Map<String, dynamic>> control(DevicePeer peer,
      Map<String, dynamic> args, bool Function() accepts) async {
    final catalog = _catalogs[peer];
    if (catalog == null) throw StateError('Sharing is disabled.');
    bool valid() => accepts() && identical(_catalogs[peer], catalog);
    if (args['op'] == 'enqueue') {
      final track = await catalog.resolve(args['id'] as String);
      if (!valid()) throw StateError('Sharing ended.');
      await _bridge.command('deviceAppend', {
        'tracks': [track],
        '_deviceAccepts': valid
      });
      if (!valid() || _bridge.player.error != null) {
        throw StateError('Could not enqueue.');
      }
      return {'ok': true};
    }
    final departure = _departures.remove(peer);
    if (departure == null || departure.id != args['id']) {
      throw StateError('Track changed.');
    }
    final result = <String, dynamic>{};
    await _bridge.command('deviceDepart', {
      'paths': _bridge.player.tracks.map((t) => t.path).toList(),
      'current': departure.path,
      '_deviceAccepts': valid,
      'result': result
    });
    final actual = result['playback'] as Playback?;
    if (actual == null ||
        !valid() ||
        actual.path != departure.path ||
        (result['accepts'] as bool Function())() == false) {
      throw StateError('Source changed.');
    }
    return {'ms': actual.positionMs, 'status': actual.status};
  }

  Future<Map<String, dynamic>> browse(
      DevicePeer peer, Map<String, dynamic> args) async {
    final result = await _bridge.link.call(peer.id, 'catalog', args);
    final items = result['items'];
    if (!_bridge._has(peer) ||
        items is! List ||
        items.length > 40 ||
        result['total'] is! int ||
        result['total'] < 0) {
      throw const FormatException();
    }
    final previews = _previews.putIfAbsent(peer, () => {});
    for (final item in items) {
      if (item is! Map ||
          item['id'] is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(item['id'])) {
        throw const FormatException();
      }
      _checkMetadata(item);
      final id = item['id'] as String;
      previews.remove(id);
      if (previews.length >= 512) previews.remove(previews.keys.first);
      previews[id] = {
        for (final field in ['title', 'artist', 'album'])
          field: DeviceCatalog.display(item[field], limit: 160),
        'durationMs': item['durationMs'] is int &&
                _range(item['durationMs'], 0, 9000000000000)
            ? item['durationMs']
            : 0,
      };
    }
    return result;
  }

  void _checkMetadata(Map item) {
    for (final key in ['title', 'artist', 'album']) {
      if (item[key] is! String || item[key].length > 4096) {
        throw const FormatException();
      }
    }
  }

  /// Stream catalog occurrences in selection order. The player owns the
  /// normal next/previous/seek behavior, including the end-of-track advance.
  Future<void> listenSelection(DevicePeer peer, List<String> ids) async {
    final player = _bridge.player;
    final previews = _previews[peer];
    if (!peer.localController ||
        !player.remoteSourcesSupported ||
        !peer.permissions.contains(DeviceLinkPermission.share) ||
        previews == null ||
        ids.isEmpty ||
        ids.length > 100 ||
        !ids.every(previews.containsKey)) {
      throw StateError('Refresh the shared selection.');
    }
    final selected = [for (final id in ids) (id, previews[id]!)];
    final prepared = <String, dynamic>{};
    await _bridge.command('devicePrepare',
        {'result': prepared, '_deviceAccepts': () => _bridge._has(peer)});
    final valid = prepared['accepts'] as bool Function();
    final link = _bridge.link;
    final tracks = <TrackItem>[];
    final urls = <String>[];
    try {
      for (final (id, preview) in selected) {
        if (!valid()) throw StateError('Cancelled.');
        Future<Map<String, dynamic>> resolve() =>
            link.call(peer.id, 'stream', {'id': id});
        final initial = tracks.isEmpty ? await resolve() : null;
        if (!valid()) throw StateError('Cancelled.');
        final url = await _client.openDeferred(
            peer, resolve, (args) => link.call(peer.id, 'stream.read', args),
            initial: initial);
        urls.add(url);
        tracks.add(TrackItem.fromSource(
            MediaSource.remote(url, kind: SourceKind.httpMedia),
            preview['title'],
            preview['durationMs'],
            preview['artist'],
            preview['album'],
            true));
      }
      if (!valid()) throw StateError('Cancelled.');
      _bridge.remote.leave();
      await player.importTracks(tracks,
          mode: SourceAddMode.appendAndPlay, accepts: valid);
      if (!valid() || player.error != null) {
        throw StateError('Check both players.');
      }
    } finally {
      // Retain exactly the routes published in the local queue, even when
      // the backend reports an error after it accepted the replacement.
      final live = player.tracks
          .where((t) => t.source.isDeviceStream)
          .map((t) => t.locator)
          .toSet();
      final known = [..._playlist, ...urls];
      _client.discard(known.where((url) => !live.contains(url)));
      _playlist = known.where(live.contains).toList();
    }
  }

  /// Pull one selected track. A handoff first checks that bytes can be read,
  /// then captures the owner's paused position once, without retrying a pause.
  Future<void> listen(DevicePeer peer, {String? id}) async {
    final player = _bridge.player;
    if (!peer.localController || !player.remoteSourcesSupported) {
      throw StateError('Streaming unavailable.');
    }
    final prepared = <String, dynamic>{};
    await _bridge.command('devicePrepare',
        {'result': prepared, '_deviceAccepts': () => _bridge._has(peer)});
    final valid = prepared['accepts'] as bool Function();
    final link = _bridge.link;
    final manifest = await link.call(
        peer.id, 'stream', id == null ? {'current': true} : {'id': id});
    _checkMetadata(manifest);
    if (!valid()) throw StateError('Cancelled.');
    final url = await _client.open(
        peer, manifest, (args) => link.call(peer.id, 'stream.read', args));
    final track = TrackItem.fromSource(
        MediaSource.remote(url, kind: SourceKind.httpMedia),
        manifest['title'],
        0,
        manifest['artist'],
        manifest['album'],
        true);
    if (!valid()) throw StateError('Cancelled.');
    if (id == null) {
      final probe = await link.call(peer.id, 'stream.read',
          {'id': manifest['id'], 'offset': 0, 'length': 1});
      if (base64Decode(probe['data']).length != 1 || !valid()) {
        throw StateError('Cannot read stream.');
      }
      final status = await link.call(
          peer.id, 'command', {'op': 'departStream', 'id': manifest['id']});
      if (!valid() ||
          status['ms'] is! int ||
          !_range(status['ms'], 0, 9000000000000) ||
          !const ['playing', 'paused', 'stopped'].contains(status['status'])) {
        throw StateError('Check both players.');
      }
      _bridge.remote.leave();
      await _bridge.command('deviceResume', {
        'tracks': [track],
        'index': 0,
        'status': status['status'],
        'ms': status['ms'],
        '_deviceAccepts': valid
      });
    } else {
      _bridge.remote.leave();
      await player.importTracks([track],
          mode: SourceAddMode.appendAndPlay, accepts: valid);
    }
    if (!valid() || player.error != null) {
      throw StateError('Check both players.');
    }
    _client.discard(_playlist);
    _playlist = [];
  }

  void dispose() {
    for (final catalog in _catalogs.values) {
      catalog.clear();
    }
    _catalogs.clear();
    _previews.clear();
    _playlist.clear();
    _departures.clear();
    _host.dispose();
    _client.dispose();
  }
}
