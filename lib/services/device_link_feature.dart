// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'device_link.dart';
import 'device_link_player.dart';

typedef DeviceLinkFeatureRequest = Future<Map<String, dynamic>> Function(
    String operation, Map<String, dynamic> arguments);

Set<DeviceLinkPermission> _permissions(dynamic value) {
  if (value is! List || value.isEmpty || value.length > 3) {
    throw const FormatException('Choose device permissions.');
  }
  return value
      .map((name) => DeviceLinkPermission.values.byName(name as String))
      .toSet();
}

/// Public presentation data: never a transport session, key, or media capability.
class DeviceLinkFeaturePeer {
  DeviceLinkFeaturePeer(Map<String, dynamic> data)
      : id = data['id'] as String,
        deviceName = data['deviceName'] as String,
        fingerprint = data['fingerprint'] as String,
        permissions = _permissions(data['permissions']);
  final String id, deviceName, fingerprint;
  final Set<DeviceLinkPermission> permissions;
}

class DeviceLinkFeatureInvitation {
  DeviceLinkFeatureInvitation(Map<String, dynamic> data)
      : code = data['code'] as String,
        expiresAt =
            DateTime.fromMillisecondsSinceEpoch(data['expiresAt'] as int);
  final String code;
  final DateTime expiresAt;
}

class DeviceLinkFeaturePairing {
  DeviceLinkFeaturePairing(Map<String, dynamic> data)
      : id = data['id'] as String,
        deviceName = data['deviceName'] as String,
        remoteAddress = InternetAddress(data['address'] as String),
        requestedPermissions = _permissions(data['permissions']);
  final String id, deviceName;
  final InternetAddress remoteAddress;
  final Set<DeviceLinkPermission> requestedPermissions;
}

class DeviceLinkFeatureOffer {
  DeviceLinkFeatureOffer(Map<String, dynamic> data)
      : id = data['id'] as String,
        peer = DeviceLinkFeaturePeer(
            Map<String, dynamic>.from(data['peer'] as Map)),
        entries = (data['entries'] as List)
            .map((entry) => Map<String, dynamic>.from(entry as Map))
            .toList(),
        handoff = data['handoff'] as bool,
        state = data['state'] as String,
        bytes = data['bytes'] as int;
  final String id, state;
  final DeviceLinkFeaturePeer peer;
  final List<Map<String, dynamic>> entries;
  final bool handoff;
  final int bytes;
}

/// Runs exclusively in the audio owner. UI engines get only [handle]'s JSON.
/// Long pairing/transfer jobs return an id immediately so cancel/revoke/close
/// remain callable while a transfer is waiting for another device.
class DeviceLinkFeatureHost {
  DeviceLinkFeatureHost(this.bridge);
  final DeviceLinkPlayer bridge;
  final Map<String, Map<String, dynamic>> _remote = {};
  final Set<String> _refreshing = {};
  final Map<String, String> _jobs = {};
  int _nextJob = 0, _nextSnapshot = 0;
  bool _disposed = false;

  Map<String, dynamic> _peerJson(DevicePeer peer) => {
        'id': peer.id,
        'deviceName': peer.deviceName,
        'fingerprint': peer.fingerprint,
        'permissions': peer.permissions.map((p) => p.name).toList(),
      };

  Map<String, dynamic> _snapshot() {
    final link = bridge.link;
    final peers = link.peers;
    _remote.removeWhere((id, _) => !peers.any((peer) => peer.id == id));
    for (final peer in peers) {
      if (peer.permissions.contains(DeviceLinkPermission.control)) {
        unawaited(_refreshPeer(peer));
      }
    }
    final invitation = link.invitation;
    return {
      'revision': ++_nextSnapshot,
      'isListening': link.isListening, 'isConnecting': link.isConnecting,
      'listeningAddress': link.listeningAddress?.address,
      'listeningPort': link.listeningPort, 'linkMessage': link.message,
      'message': bridge.message, 'sending': bridge.sending,
      'queueLength': bridge.player.tracks.length,
      'currentIndex': bridge.player.currentIndex,
      // The invitation is the one intended bearer secret: this feature alone
      // needs it for display/copy. Never include this snapshot in broadcasts.
      'invitation': invitation == null
          ? null
          : {
              'code': invitation.code,
              'expiresAt': invitation.expiresAt.millisecondsSinceEpoch,
            },
      'peers': peers.map(_peerJson).toList(),
      'pending': [
        for (final request in link.pending)
          {
            'id': request.id,
            'deviceName': request.deviceName,
            'address': request.remoteAddress.address,
            'permissions':
                request.requestedPermissions.map((p) => p.name).toList(),
          }
      ],
      'offers': [
        for (final offer in bridge.offers)
          {
            'id': offer.id, 'peer': _peerJson(offer.peer), 'state': offer.state,
            'bytes': offer.bytes, 'handoff': offer.handoff,
            // No paths, media URLs, bearer capabilities, hashes or received files.
            'entries': [
              for (final entry in offer.entries) {'title': entry['title'] ?? ''}
            ],
          }
      ],
      'remote': Map<String, dynamic>.from(_remote),
      'jobs': Map<String, String>.from(_jobs),
    };
  }

  Future<void> _refreshPeer(DevicePeer peer) async {
    if (_disposed || !_refreshing.add(peer.id)) return;
    try {
      final state =
          validateDeviceState(await bridge.link.call(peer.id, 'state', {}));
      if (!_disposed && bridge.link.peers.any((p) => identical(p, peer))) {
        _remote[peer.id] = state;
      }
    } catch (_) {
      _remote.remove(peer.id);
    } finally {
      _refreshing.remove(peer.id);
    }
  }

  DevicePeer _peer(Map<String, dynamic> args) =>
      bridge.link.peers.firstWhere((peer) => peer.id == args['peerId']);
  DeviceOffer _offer(Map<String, dynamic> args) =>
      bridge.offers.firstWhere((offer) => offer.id == args['offerId']);

  String _string(Map<String, dynamic> args, String key, {int max = 4096}) {
    final value = args[key];
    if (value is! String || value.isEmpty || value.length > max) {
      throw const FormatException('Invalid device action.');
    }
    return value;
  }

  Map<String, dynamic> _launch(Future<void> Function() work) {
    if (_jobs.values.where((state) => state == 'running').length >= 16) {
      throw StateError('Too many device actions.');
    }
    while (_jobs.length >= 64) {
      _jobs.remove(_jobs.keys.firstWhere((key) => _jobs[key] != 'running'));
    }
    final id = '${++_nextJob}';
    _jobs[id] = 'running';
    unawaited(Future<void>.sync(work).then((_) {
      if (!_disposed) _jobs[id] = 'done';
    }, onError: (Object _, StackTrace __) {
      if (!_disposed) _jobs[id] = 'failed';
    }));
    return {'jobId': id, 'snapshot': _snapshot()};
  }

  Future<Map<String, dynamic>> handle(
      String operation, Map<String, dynamic> args) async {
    if (_disposed) throw StateError('Device feature has closed.');
    switch (operation) {
      case 'snapshot':
        return {'snapshot': _snapshot()};
      case 'start':
        final address =
            InternetAddress.tryParse(_string(args, 'address', max: 64));
        if (address == null || !DeviceLink.isAllowedAddress(address)) {
          throw const FormatException('Select a private IPv4 address.');
        }
        return _launch(() => bridge.link.start(address));
      case 'createInvitation':
        bridge.link.createInvitation();
      case 'connect':
        final code = _string(args, 'code');
        final permissions = _permissions(args['permissions']);
        return _launch(() async {
          await bridge.link.connect(code, permissions: permissions);
        });
      case 'cancelConnect':
        bridge.link.cancelConnect();
      case 'approve':
        final id = _string(args, 'requestId');
        final permissions = _permissions(args['permissions']);
        return _launch(() async {
          await bridge.link.approve(id, permissions: permissions);
        });
      case 'deny':
        bridge.link.deny(_string(args, 'requestId'));
      case 'close':
        return _launch(bridge.close);
      case 'revoke':
        final peer = _peer(args);
        return _launch(() => bridge.link.revoke(peer.id));
      case 'control':
        final peer = _peer(args);
        final action = _string(args, 'command', max: 32);
        if (![
          'previous',
          'playPause',
          'stop',
          'next',
          'volume',
          'seek',
          'jumpTo'
        ].contains(action)) {
          throw const FormatException('Device command is not allowed.');
        }
        final values = <String, dynamic>{'op': action};
        if (action == 'volume') values['value'] = args['value'];
        if (action == 'seek') values['ms'] = args['ms'];
        if (action == 'jumpTo') values['queueId'] = args['queueId'];
        return _launch(() async {
          final state = validateDeviceState(
              await bridge.link.call(peer.id, 'command', values));
          if (!_disposed && bridge.link.peers.any((p) => identical(p, peer))) {
            _remote[peer.id] = state;
          }
        });
      case 'send':
        final peer = _peer(args);
        final selection = _string(args, 'selection', max: 16);
        if (selection != 'queue' && selection != 'current' ||
            args['handoff'] != null && args['handoff'] is! bool ||
            selection == 'current' && args['handoff'] == true) {
          throw const FormatException('Invalid queue selection.');
        }
        final indices = selection == 'queue'
            ? List.generate(bridge.player.tracks.length, (i) => i)
            : [bridge.player.currentIndex];
        return _launch(
            () => bridge.send(peer, indices, handoff: args['handoff'] == true));
      case 'accept':
        final offer = _offer(args);
        return _launch(() => bridge.accept(offer));
      case 'reject':
        final offer = _offer(args);
        return _launch(() => bridge.reject(offer));
      default:
        throw const FormatException('Device action is not allowed.');
    }
    return {'snapshot': _snapshot()};
  }

  /// The owning session, never a child window, closes the real device link.
  void dispose() {
    _disposed = true;
    _remote.clear();
    _jobs.clear();
  }
}

/// A local or remote UI mirror. Neither constructor creates an audio owner or
/// network listener. Explicit actions always execute in [DeviceLinkFeatureHost].
class DeviceLinkFeature extends ChangeNotifier {
  DeviceLinkFeature(
      {required DeviceLinkFeatureRequest request,
      bool Function()? isActive,
      Duration refreshInterval = const Duration(seconds: 1)})
      : _request = request,
        _isActive = isActive {
    _timer = Timer.periodic(refreshInterval, (_) {
      if ((_isActive?.call() ?? true) || _waiting.isNotEmpty) {
        unawaited(refresh());
      }
    });
    if (_isActive?.call() ?? true) unawaited(refresh());
  }
  factory DeviceLinkFeature.local(DeviceLinkPlayer bridge) {
    final host = DeviceLinkFeatureHost(bridge);
    return DeviceLinkFeature(request: host.handle).._localHost = host;
  }
  final DeviceLinkFeatureRequest _request;
  final bool Function()? _isActive;
  DeviceLinkFeatureHost? _localHost;
  late final Timer _timer;
  bool _disposed = false;
  Future<void>? _refreshTask;
  int _revision = -1;
  final Map<String, Completer<void>> _waiting = {};
  Map<String, dynamic> _state = {};
  String? connectionError;
  bool get isListening => _state['isListening'] == true;
  bool get isConnecting => _state['isConnecting'] == true;
  InternetAddress? get listeningAddress => _state['listeningAddress'] == null
      ? null
      : InternetAddress(_state['listeningAddress'] as String);
  int? get listeningPort => _state['listeningPort'] as int?;
  String get linkMessage =>
      _state['linkMessage'] as String? ?? 'Device linking is off.';
  String? get message => _state['message'] as String?;
  bool get sending => _state['sending'] == true;
  int get queueLength => _state['queueLength'] as int? ?? 0;
  int get currentIndex => _state['currentIndex'] as int? ?? -1;
  DeviceLinkFeatureInvitation? get invitation => _state['invitation'] == null
      ? null
      : DeviceLinkFeatureInvitation(
          Map<String, dynamic>.from(_state['invitation'] as Map));
  List<DeviceLinkFeaturePeer> get peers => [
        for (final p in _state['peers'] as List? ?? [])
          DeviceLinkFeaturePeer(Map<String, dynamic>.from(p as Map))
      ];
  List<DeviceLinkFeaturePairing> get pending => [
        for (final p in _state['pending'] as List? ?? [])
          DeviceLinkFeaturePairing(Map<String, dynamic>.from(p as Map))
      ];
  List<DeviceLinkFeatureOffer> get offers => [
        for (final p in _state['offers'] as List? ?? [])
          DeviceLinkFeatureOffer(Map<String, dynamic>.from(p as Map))
      ];
  Map<String, dynamic>? remoteState(String peerId) {
    final state = (_state['remote'] as Map?)?[peerId];
    return state == null ? null : Map<String, dynamic>.from(state as Map);
  }

  void _apply(Map<String, dynamic> response) {
    if (_disposed) return;
    final state = Map<String, dynamic>.from(response['snapshot'] as Map);
    final revision = state['revision'] as int? ?? 0;
    if (revision < _revision) return;
    _revision = revision;
    _state = state;
    connectionError = null;
    final jobs = _state['jobs'] as Map? ?? {};
    for (final id in _waiting.keys.toList()) {
      final status = jobs[id];
      if (status == 'done') _waiting.remove(id)!.complete();
      if (status == 'failed') {
        _waiting.remove(id)!.completeError(StateError('Device action failed.'));
      }
    }
    notifyListeners();
  }

  Future<void> refresh() {
    if (_disposed) return Future<void>.value();
    return _refreshTask ??= _fetch().whenComplete(() => _refreshTask = null);
  }

  Future<void> _fetch() async {
    try {
      _apply(await _request('snapshot', {}));
    } catch (_) {
      if (!_disposed) {
        connectionError = 'The player window is unavailable.';
        for (final done in _waiting.values) {
          done.completeError(StateError('The player window is unavailable.'));
        }
        _waiting.clear();
        notifyListeners();
      }
    }
  }

  Future<void> _action(String operation,
      [Map<String, dynamic> args = const {}]) async {
    if (_disposed) throw StateError('Device feature has closed.');
    final response = await _request(operation, args);
    if (_disposed) return;
    final id = response['jobId'] as String?;
    Completer<void>? done;
    if (id != null) _waiting[id] = done = Completer<void>();
    _apply(response);
    if (done != null) {
      try {
        await done.future.timeout(const Duration(minutes: 11));
      } finally {
        _waiting.remove(id);
      }
    }
  }

  Future<void> start(InternetAddress address) =>
      _action('start', {'address': address.address});
  Future<void> createInvitation() => _action('createInvitation');
  Future<void> connect(String code,
          {required Set<DeviceLinkPermission> permissions}) =>
      _action('connect', {
        'code': code,
        'permissions': permissions.map((p) => p.name).toList()
      });
  Future<void> cancelConnect() => _action('cancelConnect');
  Future<void> approve(String id,
          {required Set<DeviceLinkPermission> permissions}) =>
      _action('approve', {
        'requestId': id,
        'permissions': permissions.map((p) => p.name).toList()
      });
  Future<void> deny(String id) => _action('deny', {'requestId': id});
  Future<void> close() => _action('close');
  Future<void> revoke(String id) => _action('revoke', {'peerId': id});
  Future<void> control(DeviceLinkFeaturePeer peer, String command,
          Map<String, dynamic> args) =>
      _action('control', {'peerId': peer.id, 'command': command, ...args});
  Future<void> send(DeviceLinkFeaturePeer peer,
          {bool current = false, bool handoff = false}) =>
      _action('send', {
        'peerId': peer.id,
        'selection': current ? 'current' : 'queue',
        'handoff': handoff
      });
  Future<void> accept(DeviceLinkFeatureOffer offer) =>
      _action('accept', {'offerId': offer.id});
  Future<void> reject(DeviceLinkFeatureOffer offer) =>
      _action('reject', {'offerId': offer.id});

  @override
  void dispose() {
    _disposed = true;
    _timer.cancel();
    // Dispose ends view waits; owner pairing/transfers persist until explicitly
    // cancelled, declined, revoked, or linking is turned off in another window.
    for (final done in _waiting.values) {
      done.complete();
    }
    _waiting.clear();
    _state.clear();
    _localHost?.dispose();
    super.dispose();
  }
}
