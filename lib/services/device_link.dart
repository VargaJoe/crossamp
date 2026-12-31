// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'device_trust_store.dart';
import 'device_rendezvous.dart';

part 'device_duplex.dart';

part 'device_link_trust.dart';

/// Session grants. The player also enforces the negotiated role and catalog opt-in.
enum DeviceLinkPermission { control, receive, share }

typedef DeviceLinkHandler = Future<Map<String, dynamic>> Function(
  DevicePeer peer,
  String operation,
  Map<String, dynamic> arguments,
  bool Function() stillAuthorized,
);

class DeviceLinkException implements Exception {
  const DeviceLinkException(this.message, [this.code = 'failed']);

  final String message;
  final String code;

  @override
  String toString() => message;
}

class DeviceLinkInvitation {
  const DeviceLinkInvitation._(this.code, this.expiresAt);

  /// A bearer invitation. Display only for the person pairing the devices.
  final String code;
  final DateTime expiresAt;

  @override
  String toString() => 'DeviceLinkInvitation(expiresAt: $expiresAt)';
}

class DevicePairingRequest {
  DevicePairingRequest._({
    required this.id,
    required this.deviceName,
    required this.remoteAddress,
    required this.localController,
    required Set<DeviceLinkPermission> permissions,
    required this.expiresAt,
  }) : requestedPermissions = Set.unmodifiable(permissions);

  final String id;
  final String deviceName;
  final InternetAddress remoteAddress;
  final bool localController;
  final Set<DeviceLinkPermission> requestedPermissions;
  final DateTime expiresAt;
}

class DevicePeer {
  DevicePeer._({
    required this.id,
    required this.deviceName,
    required this.address,
    required this.port,
    required Set<DeviceLinkPermission> permissions,
    required this.fingerprint,
    required this.localController,
  }) : permissions = Set.unmodifiable(permissions);

  final String id;
  final String deviceName;
  final InternetAddress address;
  final int port;
  final Set<DeviceLinkPermission> permissions;

  /// Compare on both devices to check the accepted session.
  final String fingerprint;
  final bool localController;

  @override
  String toString() => 'DevicePeer($deviceName)';
}

/// Explicitly started, local-only authenticated device transport.
///
/// The application must apply its own exact operation allowlist in [onRequest]
/// and recheck [DeviceLinkHandler]'s authorization callback immediately before
/// each mutation or disclosure after an await. A request is never retried.
class DeviceLink extends ChangeNotifier {
  DeviceLink({
    required String deviceName,
    this.onRequest,
    this.trustStore,
    Duration invitationLifetime = const Duration(minutes: 2),
    this.requestTimeout = const Duration(seconds: 12),
    DateTime Function()? now,
  })  : deviceName = _name(deviceName),
        _invitationLifetime = invitationLifetime,
        _now = now ?? DateTime.now {
    if (invitationLifetime <= Duration.zero ||
        invitationLifetime > const Duration(minutes: 2) ||
        requestTimeout <= Duration.zero) {
      throw ArgumentError('Invalid device link timeout.');
    }
  }

  static const maxBodyBytes = 1024 * 1024;
  static const maxPeers = 8;
  static const _maxInflight = 8;
  static const _maxPeerInflight = 4;
  static const _maxSessionRequests = 8192;
  static const _pathPrefix = '/crossamp/link/';
  static const _scheme = 'crossamp-link:';
  static const _version = 1;

  final String deviceName;
  DeviceLinkHandler? onRequest;
  final DeviceTrustStore? trustStore;
  final _trusted = <String, _Trust>{};
  final _challenges = <String, ({String nonce, DateTime expires})>{};
  final _resuming = <String>{};
  Future<void>? _loaded;
  Future<void> _writing = Future.value();
  bool _storageError = false;
  Timer? _healthTimer;
  final Duration requestTimeout;
  final Duration _invitationLifetime;
  final DateTime Function() _now;
  final _random = Random.secure();
  final Cipher _cipher = Chacha20.poly1305Aead();
  final Map<String, _Session> _sessions = {};
  final Map<String, _RateWindow> _rates = {};
  final Set<HttpClient> _clients = {};
  InternetAddress? _outgoingAddress;
  final _channels = <_Channel>{};
  final _dialing = <_Invite>{};
  DeviceRendezvous? _search;
  _WaitingPhone? _waiting;
  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  _Invite? _invite;
  _PairAttempt? _attempt;
  Timer? _expiryTimer;
  int _generation = 0;
  int _connectGeneration = 0;
  int _inflight = 0;
  bool _isConnecting = false;
  bool _disposed = false;
  String _message = 'Device linking is off.';

  bool get isListening => _server != null || _outgoingAddress != null;
  bool get isConnecting => _isConnecting;
  InternetAddress? get listeningAddress => _outgoingAddress ?? _server?.address;
  int? get listeningPort => _outgoingAddress != null ? 0 : _server?.port;
  String get message => _message;
  List<DevicePeer> get peers => List.unmodifiable(
        _sessions.values.where((s) => s.active).map((s) => s.peer),
      );
  List<DevicePairingRequest> get pending {
    final attempt = _attempt;
    return attempt != null &&
            attempt.status == 'pending' &&
            _now().isBefore(attempt.request.expiresAt)
        ? List.unmodifiable([attempt.request])
        : const [];
  }

  DeviceLinkInvitation? get invitation {
    final invite = _invite;
    return invite != null && _now().isBefore(invite.value.expiresAt)
        ? invite.value
        : null;
  }

  /// Only RFC1918 IPv4 and loopback addresses are permitted, never a wildcard.
  static bool isAllowedAddress(InternetAddress address) {
    if (address.type != InternetAddressType.IPv4) return false;
    final b = address.rawAddress;
    return b[0] == 10 ||
        b[0] == 127 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168);
  }

  Future<void> start(InternetAddress address,
      {int port = 0, bool? outboundOnly}) async {
    if (_disposed) throw const DeviceLinkException('Device linking is closed.');
    if (!isAllowedAddress(address) || port < 0 || port > 65535) {
      throw const DeviceLinkException(
        'Select a private IPv4 network address.',
        'address',
      );
    }
    if (isListening) {
      throw const DeviceLinkException('Device linking is already running.');
    }
    final generation = ++_generation;
    await loadTrust();
    if (generation != _generation || _disposed) {
      throw const DeviceLinkException('Device linking was stopped.');
    }
    if (outboundOnly ?? (Platform.isWindows && !address.isLoopback)) {
      _outgoingAddress = address;
    } else {
      if (port == 0) {
        port =
            _trusted.values.where((t) => !t.client).firstOrNull?.listenPort ??
                0;
      }
      HttpServer server;
      try {
        server = await HttpServer.bind(address, port, shared: false);
      } catch (_) {
        throw const DeviceLinkException('The local listener could not start.');
      }
      if (_disposed || generation != _generation) {
        await server.close(force: true);
        throw const DeviceLinkException(
            'Device linking was stopped.', 'stopped');
      }
      _server = server;
      server.idleTimeout = const Duration(seconds: 10);
      _subscription = server.listen(
        (request) => unawaited(_serve(request, generation)),
        onError: (_) {},
      );
    }
    _expiryTimer = Timer.periodic(const Duration(seconds: 1), (_) => _expire());
    _healthTimer =
        Timer.periodic(const Duration(seconds: 12), (_) => _checkLinks());
    _checkLinks();
    _message = 'Ready to pair on the selected local network.';
    _changed();
  }

  DeviceLinkInvitation createInvitation() {
    _requireListener();
    _expire();
    final attempt = _attempt;
    if (attempt != null &&
        (attempt.status == 'pending' ||
            attempt.status == 'approving' ||
            (attempt.status == 'approved' && !attempt.delivered))) {
      throw const DeviceLinkException('Approve or deny the pending request.');
    }
    if (_sessions.length >= maxPeers) {
      throw const DeviceLinkException(
          'The device connection limit was reached.');
    }
    // Replacing a code invalidates its unused key immediately.
    final expires = _now().toUtc().add(_invitationLifetime);
    final id = _randomId();
    final keyBytes = _bytes(32);
    final code = '$_scheme${_encode(utf8.encode(jsonEncode({
          'v': _outgoingAddress == null ? _version : 2,
          'address': listeningAddress!.address,
          'port': listeningPort,
          'id': id,
          'key': _encode(keyBytes),
          'expires': expires.millisecondsSinceEpoch,
        })))}';
    final value = DeviceLinkInvitation._(code, expires);
    _invite = _Invite(id, SecretKey(keyBytes), value);
    _message = 'Invitation ready. It expires in two minutes.';
    if (_outgoingAddress != null) _advertiseDesktop(_invite!);
    _changed();
    return value;
  }

  Future<DevicePeer> connect(
    String invitationCode, {
    bool asController = false,
    Set<DeviceLinkPermission> permissions = const {
      DeviceLinkPermission.control,
      DeviceLinkPermission.receive,
      DeviceLinkPermission.share,
    },
  }) async {
    _requireListener();
    if (_isConnecting) {
      throw const DeviceLinkException(
          'A pairing request is already in progress.');
    }
    if (_sessions.length >= maxPeers || permissions.isEmpty) {
      throw const DeviceLinkException(
          'Choose at least one available permission.');
    }
    final target = _parseInvitation(invitationCode);
    if (target.address.address == listeningAddress!.address &&
        target.port == listeningPort) {
      throw const DeviceLinkException('Choose another device to pair with.');
    }
    final generation = _generation;
    final connectGeneration = ++_connectGeneration;
    final proofBytes = _bytes(32);
    final proof = SecretKey(proofBytes);
    final attemptId = _randomId();
    _Channel? channel;
    var connected = false;
    var pairSent = false;
    _isConnecting = true;
    _message = 'Waiting for approval on the other device.';
    _changed();
    bool current() =>
        generation == _generation &&
        connectGeneration == _connectGeneration &&
        isListening;
    try {
      if (target.port == 0) {
        channel = await _waitForDesktop(target);
      } else if (_outgoingAddress != null) {
        channel = await _dial(target.address, target.port);
      }
      if (!current()) {
        throw const DeviceLinkException('Pairing cancelled.', 'cancelled');
      }
      _message = 'Waiting for approval on the other device.';
      _changed();
      final firstId = _randomId();
      final packet =
          await _seal(target.key, target.id, firstId, 'pair-request', {
        'attempt': attemptId,
        'proof': _encode(proofBytes),
        'device': deviceName,
        'controller': asController,
        'port': listeningPort,
        'permissions': _permissionNames(permissions),
      });
      if (!current()) {
        throw const DeviceLinkException('Pairing was cancelled.', 'cancelled');
      }
      pairSent = true;
      final first = await _post(target.address, target.port, 'pair', packet,
          channel: channel);
      final firstValue = await _open(
        proof,
        first,
        attemptId,
        firstId,
        'pair-response',
      );
      _checkResult(firstValue);
      while (current() && _now().isBefore(target.expiresAt)) {
        final requestId = _randomId();
        final poll = await _seal(
          proof,
          attemptId,
          requestId,
          'poll-request',
          const {},
        );
        final response = await _post(target.address, target.port, 'poll', poll,
            channel: channel);
        if (!current()) break;
        final value = await _open(
          proof,
          response,
          attemptId,
          requestId,
          'poll-response',
        );
        _checkResult(value);
        if (value['status'] == 'approved') {
          final accepted = _permissions(value['permissions']);
          if (value['controller'] != asController ||
              accepted.isEmpty ||
              !permissions.containsAll(accepted)) {
            throw const DeviceLinkException(
                'The pairing response was invalid.');
          }
          final sessionId = _id(value['session']);
          final keyBytes = _keyBytes(value['key']);
          final peer = await _makePeer(
            sessionId,
            _name(value['device']),
            target.address,
            target.port,
            accepted,
            keyBytes,
            asController,
          );
          if (!current()) break;
          if (_sessions.length >= maxPeers ||
              _sessions.containsKey(sessionId)) {
            throw const DeviceLinkException(
                'The device connection limit was reached.');
          }
          if (channel?.closed == true) {
            throw const DeviceLinkException('Connection closed.');
          }
          _sessions[sessionId] =
              _Session(peer, SecretKey(keyBytes), true, channel);
          connected = true;
          _message = 'Connected to ${peer.deviceName}.';
          _changed();
          return peer;
        }
        if (value['status'] != 'pending') {
          throw const DeviceLinkException('Pairing was denied.', 'denied');
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      throw DeviceLinkException(
        current() ? 'The invitation expired.' : 'Pairing was cancelled.',
        current() ? 'expired' : 'cancelled',
      );
    } on DeviceLinkException catch (error) {
      if (current()) {
        _message = error.message;
        _changed();
      }
      rethrow;
    } catch (_) {
      throw const DeviceLinkException('The device could not be paired.');
    } finally {
      if (connectGeneration == _connectGeneration) {
        _isConnecting = false;
        _changed();
      }
      if (!connected && pairSent && generation == _generation && isListening) {
        // Authenticate cleanup so cancellation cannot leave an approvable
        // request or an orphan approved peer on a reachable host.
        try {
          final requestId = _randomId();
          final cancel = await _seal(
            proof,
            attemptId,
            requestId,
            'poll-request',
            const {'cancel': true},
          );
          await _post(target.address, target.port, 'poll', cancel,
              channel: channel);
        } catch (_) {
          // Unreachable hosts expire undelivered pairing requests separately.
        }
      }
      if (!connected) channel?.close();
    }
  }

  void cancelConnect() {
    if (!_isConnecting) return;
    _waiting?.cancel();
    _waiting = null;
    ++_connectGeneration;
    _isConnecting = false;
    _message = 'Pairing was cancelled.';
    _changed();
  }

  Future<DevicePeer> approve(
    String requestId, {
    Set<DeviceLinkPermission>? permissions,
  }) async {
    _expire();
    final attempt = _attempt;
    if (attempt == null ||
        attempt.request.id != requestId ||
        attempt.status != 'pending') {
      throw const DeviceLinkException(
          'This pairing request is no longer available.');
    }
    final accepted = Set<DeviceLinkPermission>.of(
      permissions ?? attempt.request.requestedPermissions,
    );
    if (accepted.isEmpty ||
        !attempt.request.requestedPermissions.containsAll(accepted)) {
      throw const DeviceLinkException(
          'Select a subset of the requested permissions.');
    }
    if (_sessions.length >= maxPeers) {
      throw const DeviceLinkException(
          'The device connection limit was reached.');
    }
    // Reserve the request before awaiting cryptography to prevent two approvals.
    attempt.status = 'approving';
    final generation = _generation;
    final sessionId = _randomId();
    final keyBytes = _bytes(32);
    final peer = await _makePeer(
      sessionId,
      attempt.request.deviceName,
      attempt.request.remoteAddress,
      attempt.port,
      accepted,
      keyBytes,
      attempt.request.localController,
    );
    if (generation != _generation ||
        !isListening ||
        _attempt != attempt ||
        attempt.status != 'approving' ||
        !_now().isBefore(attempt.request.expiresAt)) {
      throw const DeviceLinkException(
          'This pairing request is no longer available.');
    }
    // A reconnect may have occupied the last slot while the peer was built.
    if (_sessions.length >= maxPeers) {
      attempt.status = 'denied';
      _changed();
      throw const DeviceLinkException(
          'The device connection limit was reached.');
    }
    final session = _Session(peer, SecretKey(keyBytes), false, attempt.channel);
    _sessions[sessionId] = session;
    attempt.session = session;
    attempt.keyBytes = keyBytes;
    attempt.status = 'approved';
    _message = 'Connected to ${peer.deviceName}.';
    _changed();
    return peer;
  }

  void deny(String requestId) {
    final attempt = _attempt;
    if (attempt == null || attempt.request.id != requestId) return;
    if (attempt.status != 'pending' && attempt.status != 'approving') return;
    attempt.status = 'denied';
    _message = 'Pairing request denied.';
    _changed();
  }

  Future<Map<String, dynamic>> call(
    String peerId,
    String operation,
    Map<String, dynamic> arguments,
  ) async {
    final session = _sessions[peerId];
    if (session == null || !session.active || !isListening) {
      throw const DeviceLinkException(
          'The device session is no longer available.', 'revoked');
    }
    _checkPermission(session.peer, operation);
    if (session.outgoing >= _maxPeerInflight) {
      throw const DeviceLinkException(
          'Too many device requests are in progress.', 'busy');
    }
    ++session.outgoing;
    try {
      return await _call(session, operation, arguments);
    } finally {
      --session.outgoing;
    }
  }

  Future<Map<String, dynamic>> _call(
    _Session session,
    String operation,
    Map<String, dynamic> arguments,
  ) async {
    final requestId = _randomId();
    final direction = session.initiator ? 'client' : 'host';
    final packet = await _seal(
      session.key,
      session.peer.id,
      requestId,
      'rpc-request-$direction',
      {'op': operation, 'args': arguments},
    );
    if (!session.active || !identical(_sessions[session.peer.id], session)) {
      throw const DeviceLinkException(
          'The device session was revoked.', 'revoked');
    }
    final response = await _post(
      session.peer.address,
      session.peer.port,
      'rpc',
      packet,
      channel: session.channel,
    );
    final value = await _open(
      session.key,
      response,
      session.peer.id,
      requestId,
      'rpc-response-$direction',
    );
    if (!session.active) {
      throw const DeviceLinkException(
          'The device session was revoked.', 'revoked');
    }
    session.noteContact();
    _checkResult(value);
    return _map(value['result']);
  }

  Future<void> revoke(String peerId) async {
    final session = _sessions.remove(peerId);
    if (session == null) return;
    session.active = false;
    if (_attempt?.session == session) {
      _attempt!.status = 'denied';
      _attempt!.keyBytes = null;
    }
    _message = 'Device access revoked.';
    _changed();
    if (session.trustId != null) await _removeTrust(session.trustId!);
    // Local revocation takes effect before any network await. The only remaining
    // key reference is held by this bounded best-effort notification.
    try {
      final requestId = _randomId();
      final direction = session.initiator ? 'client' : 'host';
      final packet = await _seal(
        session.key,
        peerId,
        requestId,
        'rpc-request-$direction',
        const {'op': '_revoke', 'args': <String, dynamic>{}},
      );
      await _post(session.peer.address, session.peer.port, 'rpc', packet,
          channel: session.channel);
    } catch (_) {
      // Revocation is effective locally even when the peer is unavailable.
    } finally {
      session.channel?.close();
    }
  }

  Future<void> stop() async {
    ++_generation;
    _waiting?.cancel();
    _waiting = null;
    ++_connectGeneration;
    _isConnecting = false;
    for (final session in _sessions.values) {
      session.active = false;
    }
    _sessions.clear();
    _challenges.clear();
    _healthTimer?.cancel();
    _healthTimer = null;
    _stopSearch();
    _outgoingAddress = null;
    for (final channel in _channels.toList()) {
      channel.close();
    }
    _invite = null;
    _attempt = null;
    _rates.clear();
    _expiryTimer?.cancel();
    _expiryTimer = null;
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
    _clients.clear();
    final server = _server;
    _server = null;
    final subscription = _subscription;
    _subscription = null;
    _message = 'Device linking is off.';
    _changed();
    await subscription?.cancel();
    await server?.close(force: true);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }

  Future<void> _serve(HttpRequest request, int generation) async {
    final incoming = _Inbound.http(request);
    // Bound response writes too, including peers which stop reading ciphertext.
    request.response.deadline = requestTimeout * 2;
    if (generation != _generation || !isListening) {
      await _reject(incoming, HttpStatus.serviceUnavailable);
      return;
    }
    final remote = request.connectionInfo?.remoteAddress;
    if (remote == null ||
        !isAllowedAddress(remote) ||
        (request.method != 'POST' &&
            !(request.method == 'GET' && request.uri.path == _duplexPath)) ||
        request.uri.hasQuery ||
        request.uri.hasFragment ||
        !_rateAllowed(remote.address) ||
        _inflight >= _maxInflight ||
        request.contentLength > maxBodyBytes) {
      await _reject(incoming, HttpStatus.badRequest);
      return;
    }
    ++_inflight;
    var authenticated = false;
    void acceptedAuthentication() => authenticated = true;
    try {
      if (request.method == 'GET') {
        await _upgradeConnection(request, generation);
        authenticated = true;
        return;
      }
      final bytes = await _readBounded(request).timeout(requestTimeout);
      if (generation != _generation) return;
      final packet = _map(jsonDecode(utf8.decode(bytes)));
      await _dispatch(incoming, packet, remote, generation,
          acceptedAuthentication, request.uri.path);
    } catch (_) {
      await _reject(incoming, HttpStatus.badRequest);
    } finally {
      if (!authenticated) _rates[remote.address]?.failures++;
      --_inflight;
    }
  }

  Future<void> _dispatch(
      _Inbound request,
      Map<String, dynamic> packet,
      InternetAddress remote,
      int generation,
      void Function() acceptedAuthentication,
      String path) async {
    if (path == '${_pathPrefix}pair') {
      await _servePair(
          request, packet, remote, generation, acceptedAuthentication);
    } else if (path == '${_pathPrefix}poll') {
      await _servePoll(request, packet, generation, acceptedAuthentication);
    } else if (path == '${_pathPrefix}resume' ||
        path == '${_pathPrefix}confirm') {
      await _serveResume(request, packet, remote, generation,
          acceptedAuthentication, path.endsWith('/confirm'));
    } else if (path == '${_pathPrefix}rpc') {
      await _serveRpc(request, packet, generation, acceptedAuthentication);
    } else {
      await _reject(request, HttpStatus.notFound);
    }
  }

  Future<void> _servePair(
    _Inbound request,
    Map<String, dynamic> packet,
    InternetAddress remote,
    int generation,
    void Function() authenticated,
  ) async {
    _expire();
    final invite = _invite;
    if (invite == null ||
        packet['id'] != invite.id ||
        _attempt?.status == 'pending' ||
        _sessions.length >= maxPeers) {
      await _reject(request, HttpStatus.forbidden);
      return;
    }
    final requestId = _id(packet['request']);
    final value =
        await _open(invite.key, packet, invite.id, requestId, 'pair-request');
    final attemptId = _id(value['attempt']);
    final proof = SecretKey(_keyBytes(value['proof']));
    final port = request.channel != null && value['port'] == 0
        ? 0
        : _port(value['port']);
    final permissions = _permissions(value['permissions']);
    if (permissions.isEmpty || generation != _generation) {
      throw const DeviceLinkException('Invalid pairing request.');
    }
    // These checks happen after authentication and without another await. A
    // concurrent replay cannot consume the invitation twice.
    if (request.channel?.closed == true ||
        _invite != invite ||
        !_now().isBefore(invite.value.expiresAt)) {
      await _reject(request, HttpStatus.forbidden);
      return;
    }
    authenticated();
    _invite = null;
    _stopSearch();
    final attempt = _PairAttempt(
      DevicePairingRequest._(
        id: attemptId,
        deviceName: _name(value['device']),
        remoteAddress: remote,
        localController: value['controller'] != true,
        permissions: permissions,
        expiresAt: invite.value.expiresAt,
      ),
      port,
      proof,
      request.channel,
    );
    _attempt = attempt;
    _message = 'A device is requesting approval.';
    _changed();
    await _reply(
        request,
        await _seal(proof, attemptId, requestId, 'pair-response', {
          'ok': true,
          'status': 'pending',
        }));
  }

  Future<void> _servePoll(
    _Inbound request,
    Map<String, dynamic> packet,
    int generation,
    void Function() authenticated,
  ) async {
    _expire();
    final attempt = _attempt;
    if (attempt == null ||
        request.channel != attempt.channel ||
        packet['id'] != attempt.request.id) {
      await _reject(request, HttpStatus.forbidden);
      return;
    }
    final requestId = _id(packet['request']);
    final value = await _open(
        attempt.proof, packet, attempt.request.id, requestId, 'poll-request');
    if (generation != _generation ||
        _attempt != attempt ||
        attempt.seen.length >= _maxSessionRequests ||
        !attempt.seen.add(requestId)) {
      await _reject(request, HttpStatus.forbidden);
      return;
    }
    authenticated();
    if (value['cancel'] == true) {
      final session = attempt.session;
      if (session != null) {
        session.active = false;
        _sessions.remove(session.peer.id);
      }
      attempt.keyBytes = null;
      attempt.status = 'cancelled';
      _message = 'The other device cancelled pairing.';
      _changed();
      // The host may already have saved the pairing while the approval
      // response was on its way. Cancel that grant as well as the session.
      if (session?.trustId != null) await _removeTrust(session!.trustId!);
    }
    final status = attempt.status == 'approving' ? 'pending' : attempt.status;
    final result = <String, dynamic>{'ok': true, 'status': status};
    if (status == 'approved' && attempt.session!.active) {
      final session = attempt.session!;
      result.addAll({
        'session': session.peer.id,
        'key': _encode(attempt.keyBytes!),
        'device': deviceName,
        'permissions': _permissionNames(session.peer.permissions),
        'controller': !session.peer.localController,
      });
      attempt.delivered = true;
    }
    await _reply(
        request,
        await _seal(
          attempt.proof,
          attempt.request.id,
          requestId,
          'poll-response',
          result,
        ));
  }

  Future<void> _serveRpc(
    _Inbound request,
    Map<String, dynamic> packet,
    int generation,
    void Function() authenticated,
  ) async {
    final session = _sessions[packet['id']];
    if (session == null ||
        session.channel != request.channel ||
        !session.active) {
      await _reject(request, HttpStatus.forbidden);
      return;
    }
    final requestId = _id(packet['request']);
    final direction = session.initiator ? 'host' : 'client';
    final value = await _open(
      session.key,
      packet,
      session.peer.id,
      requestId,
      'rpc-request-$direction',
    );
    var requestActive = true;
    bool authorized() =>
        requestActive &&
        session.active &&
        generation == _generation &&
        identical(_sessions[session.peer.id], session) &&
        isListening;
    if (!authorized() ||
        session.incoming >= _maxPeerInflight ||
        session.seen.length >= _maxSessionRequests ||
        !session.seen.add(requestId)) {
      await _reject(request, HttpStatus.forbidden);
      return;
    }
    authenticated();
    session.noteContact();
    ++session.incoming;
    try {
      Map<String, dynamic> result;
      final operation = value['op'];
      if (operation == '_revoke') {
        session.active = false;
        _sessions.remove(session.peer.id);
        if (_attempt?.session == session) {
          _attempt!.status = 'denied';
          _attempt!.keyBytes = null;
        }
        if (session.trustId != null) await _removeTrust(session.trustId!);
        _message = 'The other device revoked this session.';
        _changed();
        result = const {'ok': true, 'result': <String, dynamic>{}};
      } else if (operation == '_ping') {
        result = const {'ok': true, 'result': <String, dynamic>{}};
      } else {
        try {
          if (operation is! String) {
            throw const DeviceLinkException('Invalid operation.');
          }
          _checkPermission(session.peer, operation);
          final handler = onRequest;
          if (handler == null) {
            throw const DeviceLinkException('Unsupported operation.');
          }
          final response = await handler(
            session.peer,
            operation,
            _map(value['args']),
            authorized,
          ).timeout(requestTimeout);
          result = authorized()
              ? {'ok': true, 'result': response}
              : const {'ok': false, 'error': 'revoked'};
        } on DeviceLinkException catch (error) {
          result = {
            'ok': false,
            'error': error.code == 'permission' ? 'permission' : 'failed'
          };
        } catch (_) {
          // Application exceptions may include file paths or media metadata.
          result = const {'ok': false, 'error': 'failed'};
        }
      }
      requestActive = false;
      final response = await _seal(
        session.key,
        session.peer.id,
        requestId,
        'rpc-response-$direction',
        result,
      );
      if (operation != '_revoke' &&
          (!session.active ||
              generation != _generation ||
              !identical(_sessions[session.peer.id], session))) {
        await _reject(request, HttpStatus.forbidden);
      } else {
        await _reply(request, response);
      }
    } finally {
      requestActive = false;
      --session.incoming;
    }
  }

  Future<Map<String, dynamic>> _post(InternetAddress address, int port,
      String endpoint, Map<String, dynamic> packet,
      {_Channel? channel}) async {
    if (channel != null) return channel.post(endpoint, packet);
    if (_outgoingAddress != null || port == 0) {
      throw const DeviceLinkException(
          'Pair again to open a two-way connection.');
    }
    if (!isAllowedAddress(address)) {
      throw const DeviceLinkException(
          'The device address is not private.', 'address');
    }
    final sourceAddress = listeningAddress;
    if (sourceAddress == null) {
      throw const DeviceLinkException('Device linking was stopped.', 'stopped');
    }
    final bytes = utf8.encode(jsonEncode(packet));
    if (bytes.length > maxBodyBytes) {
      throw const DeviceLinkException(
          'The device request is too large.', 'bounds');
    }
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = requestTimeout
      ..findProxy = (_) => 'DIRECT';
    // Callback endpoints use the actual requester IP. Pin that IP to the
    // selected listener interface on machines with several LAN/VPN interfaces.
    client.connectionFactory = (_, proxyHost, proxyPort) {
      if (proxyHost != null || proxyPort != null) {
        throw const DeviceLinkException('Device proxies are not supported.');
      }
      return Socket.startConnect(address, port, sourceAddress: sourceAddress);
    };
    _clients.add(client);
    try {
      final request = await client
          .postUrl(Uri(
            scheme: 'http',
            host: address.address,
            port: port,
            path: '$_pathPrefix$endpoint',
          ))
          .timeout(requestTimeout);
      request
        ..followRedirects = false
        ..maxRedirects = 0
        ..persistentConnection = false;
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close().timeout(requestTimeout);
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > maxBodyBytes) {
        throw const DeviceLinkException(
            'The other device rejected the request.', 'rejected');
      }
      final body = await _readBounded(response).timeout(requestTimeout);
      return _map(jsonDecode(utf8.decode(body)));
    } on DeviceLinkException {
      rethrow;
    } on TimeoutException {
      throw const DeviceLinkException(
          'The device request timed out. It was not retried.', 'timeout');
    } catch (_) {
      throw const DeviceLinkException(
          'The other device could not be reached.', 'network');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _seal(
    SecretKey key,
    String id,
    String requestId,
    String purpose,
    Map<String, dynamic> value,
  ) async {
    final plaintext = utf8.encode(jsonEncode(value));
    // Bound the pre-encryption allocation as well as the final HTTP envelope.
    if (plaintext.length > maxBodyBytes * 3 ~/ 4 - 1024) {
      throw const DeviceLinkException(
          'The device request is too large.', 'bounds');
    }
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: key,
      nonce: _bytes(12),
      aad: _aad(id, requestId, purpose),
    );
    return {
      'v': _version,
      'id': id,
      'request': requestId,
      'nonce': _encode(box.nonce),
      'body': _encode(box.cipherText),
      'mac': _encode(box.mac.bytes),
    };
  }

  Future<Map<String, dynamic>> _open(
    SecretKey key,
    Map<String, dynamic> packet,
    String id,
    String requestId,
    String purpose,
  ) async {
    try {
      if (packet['v'] != _version ||
          packet['id'] != id ||
          packet['request'] != requestId) {
        throw const FormatException();
      }
      final nonce = _decode(packet['nonce']);
      final mac = _decode(packet['mac']);
      final body = _decode(packet['body']);
      if (nonce.length != 12 ||
          mac.length != 16 ||
          body.length > maxBodyBytes) {
        throw const FormatException();
      }
      final plaintext = await _cipher.decrypt(
        SecretBox(body, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: _aad(id, requestId, purpose),
      );
      return _map(jsonDecode(utf8.decode(plaintext)));
    } catch (_) {
      throw const DeviceLinkException(
          'Device authentication failed.', 'authentication');
    }
  }

  _RemoteInvitation _parseInvitation(String code) {
    try {
      if (!code.startsWith(_scheme) || code.length > 2048) {
        throw const FormatException();
      }
      final value = _map(
          jsonDecode(utf8.decode(_decode(code.substring(_scheme.length)))));
      if (value['v'] is! int || value['port'] is! int) {
        throw const FormatException();
      }
      final reverse = value['v'] == 2 && value['port'] == 0;
      if (!reverse && value['v'] != _version) throw const FormatException();
      final host = value['address'];
      if (host is! String ||
          !RegExp(r'^(0|[1-9]\d{0,2})(\.(0|[1-9]\d{0,2})){3}$')
              .hasMatch(host)) {
        throw const FormatException();
      }
      final address = InternetAddress.tryParse(host);
      if (address == null || !isAllowedAddress(address)) {
        throw const FormatException();
      }
      final expiresValue = value['expires'];
      if (expiresValue is! int) throw const FormatException();
      final expires =
          DateTime.fromMillisecondsSinceEpoch(expiresValue, isUtc: true);
      if (!_now().isBefore(expires)) {
        throw const DeviceLinkException('The invitation expired.', 'expired');
      }
      if (expires.isAfter(_now().add(const Duration(minutes: 2, seconds: 5)))) {
        throw const FormatException();
      }
      return _RemoteInvitation(
        address,
        reverse ? 0 : _port(value['port']),
        _id(value['id']),
        SecretKey(_keyBytes(value['key'])),
        expires,
      );
    } on DeviceLinkException {
      rethrow;
    } catch (_) {
      throw const DeviceLinkException(
          'This device invitation is invalid.', 'invitation');
    }
  }

  Future<DevicePeer> _makePeer(
    String id,
    String name,
    InternetAddress address,
    int port,
    Set<DeviceLinkPermission> permissions,
    List<int> key,
    bool localController,
  ) async {
    final hash = await Sha256().hash(key);
    final fingerprint = hash.bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return DevicePeer._(
      id: id,
      deviceName: name,
      address: address,
      port: port,
      permissions: permissions,
      fingerprint: fingerprint,
      localController: localController,
    );
  }

  static DeviceLinkPermission? _requiredPermission(String operation) {
    switch (operation.split('.').first) {
      case 'state':
      case 'command':
      case 'control':
        return DeviceLinkPermission.control;
      case 'offer':
      case 'receive':
      case 'start':
      case 'commit':
      case 'cancel':
      case 'status':
        return DeviceLinkPermission.receive;
      case 'media':
      case 'catalog':
      case 'stream':
        return DeviceLinkPermission.share;
      default:
        return null;
    }
  }

  static void _checkPermission(DevicePeer peer, String operation) {
    final required = _requiredPermission(operation);
    if (required == null) {
      throw const DeviceLinkException(
          'Unsupported device operation.', 'unsupported');
    }
    if (!peer.permissions.contains(required)) {
      throw const DeviceLinkException(
          'This device permission was not approved.', 'permission');
    }
  }

  static void _checkResult(Map<String, dynamic> result) {
    if (result['ok'] == true) return;
    switch (result['error']) {
      case 'permission':
        throw const DeviceLinkException(
            'This device permission was not approved.', 'permission');
      case 'revoked':
        throw const DeviceLinkException(
            'The device session was revoked.', 'revoked');
      default:
        throw const DeviceLinkException('The remote request failed.');
    }
  }

  bool _rateAllowed(String address) {
    final now = _now();
    _rates.removeWhere(
        (_, rate) => now.difference(rate.start) >= const Duration(minutes: 1));
    if (_rates.length >= 64 && !_rates.containsKey(address)) return false;
    final rate = _rates.putIfAbsent(address, () => _RateWindow(now));
    // Authenticated chunks use the bounded session/in-flight budgets. Charging
    // them to a per-minute IP budget would fail large, fast local transfers.
    return rate.failures < 120;
  }

  void _expire() {
    var changed = false;
    if (_invite != null && !_now().isBefore(_invite!.value.expiresAt)) {
      _invite = null;
      _stopSearch();
      changed = true;
    }
    final attempt = _attempt;
    if (attempt != null && !_now().isBefore(attempt.request.expiresAt)) {
      if (!attempt.delivered && attempt.session != null) {
        attempt.session!.active = false;
        _sessions.remove(attempt.session!.peer.id);
      }
      _attempt = null;
      changed = true;
    }
    if (changed) {
      _message = 'The pairing invitation expired.';
      _changed();
    }
  }

  void _requireListener() {
    if (!isListening) {
      throw const DeviceLinkException(
          'Start device linking on this device first.', 'stopped');
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  List<int> _bytes(int count) =>
      List<int>.generate(count, (_) => _random.nextInt(256));
  String _randomId() => _encode(_bytes(16));
  static List<int> _aad(String id, String requestId, String purpose) => utf8
      .encode('crossamp-device-link-v1\u0000$purpose\u0000$id\u0000$requestId');
  static String _encode(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
  static Uint8List _decode(dynamic value) {
    if (value is! String ||
        value.length > maxBodyBytes ||
        !RegExp(r'^[A-Za-z0-9_-]*$').hasMatch(value)) {
      throw const FormatException();
    }
    return base64Url.decode(base64Url.normalize(value));
  }

  static List<int> _keyBytes(dynamic value) {
    final bytes = _decode(value);
    if (bytes.length != 32) throw const FormatException();
    return bytes;
  }

  static String _id(dynamic value) {
    if (value is! String || !RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(value)) {
      throw const FormatException();
    }
    return value;
  }

  static int _port(dynamic value) {
    if (value is! int || value < 1 || value > 65535) {
      throw const FormatException();
    }
    return value;
  }

  static String _name(dynamic value) {
    if (value is! String) return 'CrossAmp device';
    final name = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
    if (name.isEmpty) return 'CrossAmp device';
    return String.fromCharCodes(name.runes.take(80));
  }

  static Map<String, dynamic> _map(dynamic value) {
    if (value is! Map<String, dynamic>) throw const FormatException();
    return value;
  }

  static List<String> _permissionNames(Set<DeviceLinkPermission> permissions) =>
      permissions.map((p) => p.name).toList()..sort();

  static Set<DeviceLinkPermission> _permissions(dynamic value) {
    if (value is! List || value.length > DeviceLinkPermission.values.length) {
      throw const FormatException();
    }
    final result = <DeviceLinkPermission>{};
    for (final item in value) {
      if (item is! String) throw const FormatException();
      final permission =
          DeviceLinkPermission.values.where((p) => p.name == item).firstOrNull;
      if (permission == null || !result.add(permission)) {
        throw const FormatException();
      }
    }
    return result;
  }

  static Future<Uint8List> _readBounded(Stream<List<int>> stream) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > maxBodyBytes) {
        throw const DeviceLinkException(
            'The device request is too large.', 'bounds');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  static Future<void> _reply(
      _Inbound incoming, Map<String, dynamic> packet) async {
    if (incoming.channel != null) {
      incoming.channel!.send(incoming.number, packet);
      incoming.replied = true;
      return;
    }
    final request = incoming.http!;
    final bytes = utf8.encode(jsonEncode(packet));
    if (bytes.length > maxBodyBytes) {
      await _reject(incoming, HttpStatus.requestEntityTooLarge);
      return;
    }
    request.response
      ..statusCode = HttpStatus.ok
      ..persistentConnection = false;
    request.response.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    request.response
      ..contentLength = bytes.length
      ..add(bytes);
    await request.response.close();
  }

  static Future<void> _reject(_Inbound incoming, int status) async {
    try {
      if (incoming.replied) return;
      if (incoming.channel != null) {
        incoming.channel!.send(incoming.number, null);
        incoming.replied = true;
        return;
      }
      final request = incoming.http!;
      request.response
        ..statusCode = status
        ..persistentConnection = false
        ..contentLength = 0;
      await request.response.close();
    } catch (_) {
      // The connection may already have been closed by stop or a timeout.
    }
  }
}

class _Invite {
  _Invite(this.id, this.key, this.value);
  final String id;
  final SecretKey key;
  final DeviceLinkInvitation value;
}

class _RemoteInvitation {
  _RemoteInvitation(this.address, this.port, this.id, this.key, this.expiresAt);
  final InternetAddress address;
  final int port;
  final String id;
  final SecretKey key;
  final DateTime expiresAt;
}

class _PairAttempt {
  _PairAttempt(this.request, this.port, this.proof, this.channel);
  final _Channel? channel;
  final DevicePairingRequest request;
  final int port;
  final SecretKey proof;
  final Set<String> seen = {};
  String status = 'pending';
  _Session? session;
  List<int>? keyBytes;
  bool delivered = false;
}

class _Session {
  _Session(this.peer, this.key, this.initiator, this.channel);
  final _Channel? channel;
  final DevicePeer peer;
  final SecretKey key;
  final bool initiator;
  final Set<String> seen = {};
  String? trustId;
  int missed = 0;
  bool checking = false;
  bool contacted = false;
  void noteContact() {
    contacted = true;
    missed = 0;
  }

  bool active = true;
  int incoming = 0;
  int outgoing = 0;
}

class _RateWindow {
  _RateWindow(this.start);
  final DateTime start;
  int failures = 0;
}
