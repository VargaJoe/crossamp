// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

part of 'device_link_player.dart';

/// Only the explicitly selected player is polled. Its presentation is never
/// written to the controller's local queue, settings or listening history.
class DeviceRemote {
  DeviceRemote(this._bridge);
  final DeviceLinkPlayer _bridge;
  DevicePeer? _peer;
  DevicePeer? get peer => _peer;
  Timer? _timer;
  int _revision = 0, _selection = 0, _session = 0;
  bool _polling = false, _sending = false;
  Map<String, dynamic> _view = {};
  Map<String, dynamic> get view => _view;
  bool get active => _peer != null;
  bool get offline => _view['remoteOffline'] == true;
  Future<Map<String, dynamic>> queuePage(DevicePeer peer, int offset) async {
    final page = await _bridge.link
        .call(peer.id, 'command', {'op': 'queuePage', 'offset': offset});
    final items = page['items'];
    final revision = page['revision'];
    final total = page['total'];
    final start = page['offset'];
    if (items is! List ||
        items.length > DeviceCatalog.pageSize ||
        revision is! String ||
        !RegExp(r'^[a-f0-9]{48}$').hasMatch(revision) ||
        total is! int ||
        start is! int ||
        start < 0 ||
        start + items.length > total ||
        page['current'] is! int) {
      throw const FormatException('Invalid queue page.');
    }
    return {
      'revision': revision,
      'offset': start,
      'total': total,
      'current': page['current'],
      'items': [
        for (final item in items)
          {
            'title': DeviceCatalog.display(item['title'], limit: 160),
            'artist': DeviceCatalog.display(item['artist'], limit: 120),
          },
      ],
    };
  }

  Future<void> editQueue(DevicePeer peer, String revision, int index,
      {int? to}) async {
    final result = await _bridge.link.call(peer.id, 'command', {
      'op': to == null ? 'queueRemove' : 'queueMove',
      'revision': revision,
      'index': index,
      if (to != null) 'to': to,
    });
    if (result['ok'] != true) throw StateError('Queue edit unavailable.');
    if (identical(peer, _peer)) await refresh();
  }

  Future<void> _tail = Future.value();
  final Map<String, String> _ids = {};
  final Map<String, Map<String, dynamic>> _sliders = {};

  void _update(Map<String, dynamic> state) {
    final queue = state['queue'] as List;
    final index = state['index'] as int;
    final items = <TrackItem>[];
    final ids = <String, String>{};
    for (final item in queue) {
      final id = item['queueId'] as String;
      final source = item['live'] == true
          ? MediaSource.remote('https://remote.invalid/$id')
          : MediaSource.localFile('remote-$id');
      items.add(TrackItem.fromSource(
          source,
          item['title'] as String,
          item['durationMs'] as int? ?? 0,
          item['artist'] as String,
          item['album'] as String));
      ids[items.last.path] = id;
    }
    final current = index >= 0 && index < items.length ? items[index] : null;
    final bands = state['bands'];
    if (bands is! List ||
        bands.length != 10 ||
        !bands.every(_gain) ||
        !_gain(state['preamp']) ||
        !_range(state['balance'], -1, 1)) {
      throw const FormatException('Invalid remote equalizer.');
    }
    _ids
      ..clear()
      ..addAll(ids);
    _view = {
      'remoteName': _peer!.deviceName,
      'remoteOffline': false,
      'tracks': items.map((t) => t.toJson()).toList(),
      'currentIndex': current == null ? -1 : index,
      'playback': Playback(
        title: current?.displayTitle ?? 'Empty queue',
        path: current?.path ?? '',
        status: state['status'] as String,
        positionMs: state['positionMs'] as int,
        durationMs: state['durationMs'] as int,
        volume: (state['volume'] as num).toDouble(),
        balance: (state['balance'] as num).toDouble(),
      ).toJson(),
      'bands': bands,
      'preamp': state['preamp'],
      'eqEnabled': state['eqEnabled'] == true,
      'shuffle': state['shuffle'] == true,
      'repeat': state['repeat'] == true,
      'activeEqPreset': EqualizerPreset.customName,
      'eqPresets': const [],
      'radioConnectionState': null,
      'visibleTransitionNotice': null,
    };
    _bridge.onRemoteChanged?.call();
  }

  Future<void> select(DevicePeer peer) async {
    if (!peer.localController || !_bridge._has(peer)) {
      throw StateError('This device is the player.');
    }
    final ticket = ++_selection;
    final state =
        validateDeviceState(await _bridge.link.call(peer.id, 'state', {}));
    if (ticket != _selection || !_bridge._has(peer)) return;
    // Supersede any earlier local stream or handoff preparation and wait
    // behind already queued local starts before displaying the remote owner.
    final prepared = <String, dynamic>{};
    await _bridge.command('devicePrepare', {
      'result': prepared,
      '_deviceAccepts': () => ticket == _selection && _bridge._has(peer),
    });
    final valid = prepared['accepts'] as bool Function();
    await _bridge.player.pause(accepts: valid, onlyIfPlaying: true);
    if (!valid()) return;
    if (_bridge.player.playback.status == 'playing') {
      throw StateError('Pause local playback first.');
    }
    ++_revision;
    ++_session;
    _sliders.clear();
    _peer = peer;
    try {
      _update(state);
    } catch (_) {
      leave();
      rethrow;
    }
    _timer?.cancel();
    _timer =
        Timer.periodic(const Duration(seconds: 1), (_) => unawaited(refresh()));
  }

  Future<void> refresh() async {
    final peer = _peer;
    if (_polling || _sending || peer == null) return;
    _polling = true;
    final ticket = _revision;
    try {
      final state =
          validateDeviceState(await _bridge.link.call(peer.id, 'state', {}));
      if (ticket == _revision && identical(peer, _peer)) _update(state);
    } catch (_) {
      if (ticket == _revision && identical(peer, _peer)) _unavailable();
    } finally {
      _polling = false;
    }
  }

  void _unavailable() {
    _view['remoteOffline'] = true;
    _bridge.onRemoteChanged?.call();
  }

  void leave() {
    ++_revision;
    ++_selection;
    ++_session;
    _timer?.cancel();
    _sliders.clear();
    _ids.clear();
    _view = {};
    _peer = null;
    if (!_bridge._disposed) _bridge.onRemoteChanged?.call();
  }

  static const controls = {
    'play',
    'pause',
    'playPause',
    'stop',
    'next',
    'previous',
    'seek',
    'volume',
    'balance',
    'shuffle',
    'repeat',
    'eq',
    'playIndex',
    'jumpTo'
  };

  Future<void> send(String op, Map<String, dynamic> args) {
    final peer = _peer;
    if (peer == null || !controls.contains(op) || offline) {
      return Future.value();
    }
    final values = <String, dynamic>{...args, 'op': op};
    if (op == 'playIndex' || op == 'jumpTo') {
      final queue = _view['tracks'] as List;
      final i = args['index'];
      final path = args['path'] ??
          (i is int && i >= 0 && i < queue.length ? queue[i]['path'] : null);
      if (path is! String || !queue.any((item) => item['path'] == path)) {
        return Future.value();
      }
      values.clear();
      values['op'] = 'jumpTo';
      values['queueId'] = _ids[path];
    }
    // Slider drags should not queue a backlog of stale intermediate values.
    final key = switch (op) {
      'volume' || 'balance' || 'seek' => op,
      'eq' when args['band'] != null => 'band-${args['band']}',
      'eq' when args['preamp'] != null => 'preamp',
      _ => null
    };
    if (key != null) {
      final queued = _sliders.containsKey(key);
      _sliders[key] = values;
      if (queued) return _tail;
    }
    final session = _session;
    return _tail = _tail.then((_) async {
      if (session != _session || !identical(_peer, peer)) return;
      final request = key == null ? values : _sliders.remove(key);
      if (request == null || offline) return;
      final ticket = ++_revision;
      _sending = true;
      try {
        final state = validateDeviceState(
            await _bridge.link.call(peer.id, 'command', request));
        if (ticket == _revision && identical(_peer, peer)) _update(state);
      } catch (_) {
        if (ticket == _revision && identical(_peer, peer)) _unavailable();
      } finally {
        _sending = false;
      }
    });
  }
}

bool _range(dynamic value, num low, num high) =>
    value is num && value.isFinite && value >= low && value <= high;
bool _gain(dynamic value) => _range(value, -12, 12);
