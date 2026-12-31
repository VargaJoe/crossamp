// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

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
        localController = data['localController'] == true,
        sharing = data['sharing'] == true,
        permissions = _permissions(data['permissions']);
  final String id, deviceName, fingerprint;
  final bool localController, sharing;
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
        localController = data['localController'] == true,
        requestedPermissions = _permissions(data['permissions']);
  final String id, deviceName;
  final InternetAddress remoteAddress;
  final bool localController;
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
        sync = data['sync'] == true,
        state = data['state'] as String,
        bytes = data['bytes'] as int;
  final String id, state;
  final DeviceLinkFeaturePeer peer;
  final List<Map<String, dynamic>> entries;
  final bool handoff, sync;
  final int bytes;
}

/// Runs exclusively in the audio owner. UI engines get only [handle]'s JSON.
/// Long pairing/transfer jobs return an id immediately so cancel/revoke/close
/// remain callable while a transfer is waiting for another device.
class DeviceLinkFeatureHost {
  DeviceLinkFeatureHost(this.bridge);
  final DeviceLinkPlayer bridge;
  final Map<String, String> _jobs = {};
  int _nextJob = 0, _nextSnapshot = 0;
  bool _disposed = false;

  Map<String, dynamic> _peerJson(DevicePeer peer) => {
        'id': peer.id,
        'deviceName': peer.deviceName,
        'fingerprint': peer.fingerprint,
        'localController': peer.localController,
        'sharing': bridge.music.sharing(peer),
        'permissions': peer.permissions.map((p) => p.name).toList(),
      };

  Map<String, dynamic> _snapshot() {
    final link = bridge.link;
    final peers = link.peers;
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
      'savedDevices': link.savedDevices,
      'canSave': link.trustStore != null,
      'storageError': link.storageError,
      'peers': peers.map(_peerJson).toList(),
      'pending': [
        for (final request in link.pending)
          {
            'id': request.id,
            'deviceName': request.deviceName,
            'address': request.remoteAddress.address,
            'localController': request.localController,
            'permissions':
                request.requestedPermissions.map((p) => p.name).toList(),
          }
      ],
      'offers': [
        for (final offer in bridge.offers)
          {
            'id': offer.id, 'peer': _peerJson(offer.peer), 'state': offer.state,
            'bytes': offer.bytes, 'handoff': offer.handoff, 'sync': offer.sync,
            // No paths, media URLs, bearer capabilities, hashes or received files.
            'entries': [
              for (final entry in offer.entries) {'title': entry['title'] ?? ''}
            ],
          }
      ],
      'controllerTarget': bridge.remote.peer?.id,
      'sentBytes': bridge.sentBytes, 'totalBytes': bridge.totalBytes,
      'jobs': Map<String, String>.from(_jobs),
    };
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
        await bridge.link.loadTrust();
        return {'snapshot': _snapshot()};
      case 'start':
        final address =
            InternetAddress.tryParse(_string(args, 'address', max: 64));
        if (address == null || !DeviceLink.isAllowedAddress(address)) {
          throw const FormatException('Select a private IPv4 address.');
        }
        final outboundOnly = args['outboundOnly'];
        if (outboundOnly != null && outboundOnly is! bool) {
          throw const FormatException('Choose a valid connection mode.');
        }
        return _launch(() =>
            bridge.link.start(address, outboundOnly: outboundOnly as bool?));
      case 'remember':
        return _launch(() => bridge.link.remember(_peer(args).id));
      case 'reconnect':
        return _launch(() => bridge.link.reconnect(_string(args, 'id')));
      case 'forget':
        return _launch(() => bridge.link.forget(_string(args, 'id')));
      case 'clearTrust':
        return _launch(bridge.link.clearTrust);
      case 'setAuto':
        return _launch(() =>
            bridge.link.setAuto(_string(args, 'id'), args['enabled'] == true));
      case 'createInvitation':
        bridge.link.createInvitation();
      case 'dialPhone':
        final endpoint = _string(args, 'endpoint', max: 21);
        return _launch(() => bridge.link.dialPhone(endpoint));
      case 'connect':
        final code = _string(args, 'code');
        final permissions = _permissions(args['permissions']);
        return _launch(() async {
          await bridge.link.connect(code,
              permissions: permissions,
              asController: args['controller'] == true);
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
      case 'remote':
        final peer = _peer(args);
        return _launch(() => bridge.remote.select(peer));
      case 'local':
        bridge.remote.leave();
      case 'shareMusic':
        bridge.music.share(_peer(args), args['enabled'] == true);
      case 'queuePage':
        return bridge.remote.queuePage(_peer(args), args['offset'] as int);
      case 'editQueue':
        final peer = _peer(args);
        final revision = _string(args, 'revision', max: 48);
        final index = args['index'] as int;
        final to = args['to'] as int?;
        return _launch(
            () => bridge.remote.editQueue(peer, revision, index, to: to));
      case 'browse':
        return bridge.music.browse(_peer(args), {
          'source': args['source'],
          'query': args['query'],
          'offset': args['offset']
        });
      case 'listen':
        final peer = _peer(args);
        final id = args['current'] == true ? null : _string(args, 'id');
        return _launch(() => bridge.music.listen(peer, id: id));
      case 'listenSelection':
        final peer = _peer(args);
        final ids = args['ids'];
        if (ids is! List || ids.isEmpty || ids.length > 100) {
          throw const FormatException('Invalid selection.');
        }
        return _launch(
            () => bridge.music.listenSelection(peer, ids.cast<String>()));
      case 'enqueue':
        final peer = _peer(args);
        final id = _string(args, 'id');
        return _launch(() async {
          await bridge.link
              .call(peer.id, 'command', {'op': 'enqueue', 'id': id});
          await bridge.remote.refresh();
        });
      case 'send':
        final peer = _peer(args);
        final selection = _string(args, 'selection', max: 16);
        if (selection != 'queue' && selection != 'current' ||
            args['handoff'] != null && args['handoff'] is! bool ||
            selection == 'current' &&
                args['handoff'] == true &&
                args['prepared'] != true) {
          throw const FormatException('Invalid queue selection.');
        }
        final indices = selection == 'queue'
            ? List.generate(bridge.player.tracks.length, (i) => i)
            : [bridge.player.currentIndex];
        return _launch(() => bridge.send(peer, indices,
            handoff: args['handoff'] == true,
            sync: args['sync'] == true,
            preparedOnly: args['prepared'] == true));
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
  bool get outboundOnly => isListening && listeningPort == 0;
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
  String? get controllerTarget => _state['controllerTarget'] as String?;
  int get sentBytes => _state['sentBytes'] as int? ?? 0;
  int get totalBytes => _state['totalBytes'] as int? ?? 0;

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

  Future<void> start(InternetAddress address, {bool? outboundOnly}) =>
      _action('start', {
        'address': address.address,
        if (outboundOnly != null) 'outboundOnly': outboundOnly,
      });
  List<Map<String, dynamic>> get savedDevices => [
        for (final d in _state['savedDevices'] as List? ?? [])
          Map<String, dynamic>.from(d as Map),
      ];
  bool get canSave => _state['canSave'] == true;
  bool get storageError => _state['storageError'] == true;
  Future<void> remember(String id) => _action('remember', {'peerId': id});
  Future<void> forget(String id) => _action('forget', {'id': id});
  Future<void> reconnect(String id) => _action('reconnect', {'id': id});
  Future<void> clearTrust() => _action('clearTrust');
  Future<void> setAuto(String id, bool enabled) =>
      _action('setAuto', {'id': id, 'enabled': enabled});
  Future<void> createInvitation() => _action('createInvitation');
  Future<void> dialPhone(String endpoint) =>
      _action('dialPhone', {'endpoint': endpoint});
  Future<void> connect(String code,
          {required Set<DeviceLinkPermission> permissions,
          bool asController = false}) =>
      _action('connect', {
        'controller': asController,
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
  Future<void> remote(DeviceLinkFeaturePeer peer) =>
      _action('remote', {'peerId': peer.id});
  Future<void> local() => _action('local');
  Future<void> shareMusic(DeviceLinkFeaturePeer peer, bool enabled) =>
      _action('shareMusic', {'peerId': peer.id, 'enabled': enabled});
  Future<Map<String, dynamic>> queuePage(
          DeviceLinkFeaturePeer peer, int offset) =>
      _request('queuePage', {'peerId': peer.id, 'offset': offset});
  Future<void> editQueue(DeviceLinkFeaturePeer peer, String revision, int index,
          {int? to}) =>
      _action('editQueue', {
        'peerId': peer.id,
        'revision': revision,
        'index': index,
        if (to != null) 'to': to,
      });
  Future<Map<String, dynamic>> browse(DeviceLinkFeaturePeer peer, String source,
          String query, int offset) =>
      _request('browse', {
        'peerId': peer.id,
        'source': source,
        'query': query,
        'offset': offset
      });
  Future<void> listen(DeviceLinkFeaturePeer peer, {String? id}) =>
      _action('listen', {'peerId': peer.id, 'id': id, 'current': id == null});
  Future<void> listenSelection(DeviceLinkFeaturePeer peer, List<String> ids) =>
      _action('listenSelection', {'peerId': peer.id, 'ids': ids});
  Future<void> enqueue(DeviceLinkFeaturePeer peer, String id) =>
      _action('enqueue', {'peerId': peer.id, 'id': id});
  Future<void> send(DeviceLinkFeaturePeer peer,
          {bool current = false,
          bool handoff = false,
          bool sync = false,
          bool prepared = false}) =>
      _action('send', {
        'peerId': peer.id,
        'selection': current ? 'current' : 'queue',
        'handoff': handoff,
        'sync': sync,
        'prepared': prepared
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
