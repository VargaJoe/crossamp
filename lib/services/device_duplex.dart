// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

part of 'device_link.dart';

// Upgrade the phone's existing HTTP listener once. Both ends can then issue
// requests concurrently without an inbound desktop listener. The original
// authenticated envelopes, permissions and replay checks remain in force.
const _upgrade = 'crossamp-duplex/1';
const _duplexPath = '${DeviceLink._pathPrefix}duplex';

class _Inbound {
  _Inbound.http(this.http)
      : channel = null,
        number = 0;
  _Inbound.frame(this.channel, this.number) : http = null;
  final HttpRequest? http;
  final _Channel? channel;
  final int number;
  bool replied = false;
}

class _Channel {
  _Channel(this.owner, this.socket, this.outbound)
      : generation = owner._generation,
        remote = socket.remoteAddress {
    socket.setOption(SocketOption.tcpNoDelay, true);
    socket.done.catchError((Object _) {
      close();
    });
    socket.listen(_read, onError: (Object _) => close(), onDone: close);
    _idle = Timer(owner.requestTimeout, close);
  }
  final DeviceLink owner;
  final Socket socket;
  final bool outbound;
  final InternetAddress remote;
  final int generation;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _header = ByteData(4);
  Future<void> _writing = Future.value();
  int _readBytes = 0, _sequence = 0, _writes = 0;
  Uint8List? _payload;
  Timer? _idle;
  bool closed = false;

  void touch() {
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 55), close);
  }

  // Read an exact bounded length before allocating a message. Socket events
  // can split a header or contain several interleaved calls and replies.
  void _read(Uint8List bytes) {
    var offset = 0;
    try {
      while (offset < bytes.length && !closed) {
        final destination = _payload ?? _header.buffer.asUint8List();
        final count =
            min(bytes.length - offset, destination.length - _readBytes);
        destination.setRange(_readBytes, _readBytes + count, bytes, offset);
        offset += count;
        _readBytes += count;
        if (_readBytes != destination.length) continue;
        _readBytes = 0;
        if (_payload == null) {
          final length = _header.getUint32(0);
          if (length == 0 || length > DeviceLink.maxBodyBytes + 128) {
            throw const FormatException();
          }
          _payload = Uint8List(length);
        } else {
          _payload = null;
          final frame = DeviceLink._map(jsonDecode(utf8.decode(destination)));
          final id = frame['n'];
          if (id is! int || id <= 0 || id > 0x7fffffff) {
            throw const FormatException();
          }
          final op = frame['op'];
          if (op == null) {
            final waiter = _pending.remove(id);
            if (waiter == null) {
              continue; // A late reply to a timed-out request.
            }
            final body = frame['body'];
            if (body is Map<String, dynamic>) {
              waiter.complete(body);
            } else {
              waiter.completeError(const DeviceLinkException(
                  'The other device rejected the request.', 'rejected'));
            }
          } else if (op is String && op.length <= 12) {
            unawaited(owner._serveFrame(
                this, id, op, DeviceLink._map(frame['body'])));
          } else {
            throw const FormatException();
          }
        }
      }
    } catch (_) {
      close();
    }
  }

  void send(int n, Map<String, dynamic>? body, [String? op]) {
    if (closed || _writes >= 16) {
      close();
      throw const DeviceLinkException('Connection closed.', 'network');
    }
    final data = utf8
        .encode(jsonEncode({'n': n, if (op != null) 'op': op, 'body': body}));
    if (data.length > DeviceLink.maxBodyBytes + 128) {
      throw const DeviceLinkException(
          'The device request is too large.', 'bounds');
    }
    final header = ByteData(4)..setUint32(0, data.length);
    // Dart disallows adding data while flush is pending. Serialize only
    // writes, so a response never blocks a request in the other direction.
    ++_writes;
    _writing = _writing.then((_) async {
      if (closed) return;
      socket.add(header.buffer.asUint8List());
      socket.add(data);
      await socket.flush().timeout(owner.requestTimeout);
      --_writes;
    }).catchError((Object _) {
      close();
    });
  }

  Future<Map<String, dynamic>> post(
      String op, Map<String, dynamic> packet) async {
    if (_pending.length >= DeviceLink._maxInflight) {
      throw const DeviceLinkException(
          'Too many device requests are in progress.', 'busy');
    }
    final id = ++_sequence;
    final result = Completer<Map<String, dynamic>>();
    send(id, packet, op);
    _pending[id] = result;
    try {
      final reply = await result.future.timeout(owner.requestTimeout);
      touch();
      return reply;
    } on TimeoutException {
      throw const DeviceLinkException(
          'The device request timed out. It was not retried.', 'timeout');
    } finally {
      _pending.remove(id);
    }
  }

  void close() {
    if (closed) return;
    closed = true;
    _idle?.cancel();
    socket.destroy();
    for (final c in _pending.values) {
      c.completeError(
          const DeviceLinkException('Connection closed.', 'network'));
    }
    _pending.clear();
    owner._lost(this);
  }
}

extension _DuplexTransport on DeviceLink {
  _Channel _attach(Socket socket, int generation, {required bool outbound}) {
    if (generation != _generation ||
        !isListening ||
        _channels.length >= DeviceLink.maxPeers + 4 ||
        !DeviceLink.isAllowedAddress(socket.remoteAddress)) {
      socket.destroy();
      throw const DeviceLinkException('Device link is unavailable.');
    }
    final c = _Channel(this, socket, outbound);
    _channels.add(c);
    return c;
  }

  Future<void> _upgradeConnection(HttpRequest request, int generation) async {
    if (request.headers.value(HttpHeaders.upgradeHeader) != _upgrade ||
        request.contentLength > 0 ||
        request.headers.chunkedTransferEncoding ||
        _channels.length >= DeviceLink.maxPeers + 4) {
      await DeviceLink._reject(_Inbound.http(request), HttpStatus.badRequest);
      return;
    }
    final response = request.response;
    response.statusCode = HttpStatus.switchingProtocols;
    response.headers.set(HttpHeaders.connectionHeader, 'Upgrade');
    response.headers.set(HttpHeaders.upgradeHeader, _upgrade);
    response.deadline = null;
    final socket = await response.detachSocket().timeout(requestTimeout);
    _attach(socket, generation, outbound: false);
  }

  Future<_Channel> _dial(InternetAddress address, int port) async {
    final local = listeningAddress;
    final generation = _generation;
    if (local == null ||
        !DeviceLink.isAllowedAddress(address) ||
        port <= 0 ||
        port > 65535 ||
        local.isLoopback != address.isLoopback) {
      throw const DeviceLinkException('Choose a private device address.');
    }
    final client = HttpClient()
      ..connectionTimeout = requestTimeout
      ..findProxy = (_) => 'DIRECT';
    client.connectionFactory = (_, host, proxyPort) =>
        Socket.startConnect(address, port, sourceAddress: local);
    _clients.add(client);
    try {
      final request = await client
          .getUrl(Uri(
              scheme: 'http',
              host: address.address,
              port: port,
              path: _duplexPath))
          .timeout(requestTimeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.connectionHeader, 'Upgrade');
      request.headers.set(HttpHeaders.upgradeHeader, _upgrade);
      final response = await request.close().timeout(requestTimeout);
      if (response.statusCode != HttpStatus.switchingProtocols ||
          response.headers.value(HttpHeaders.upgradeHeader) != _upgrade) {
        throw const FormatException();
      }
      final socket = await response.detachSocket().timeout(requestTimeout);
      return _attach(socket, generation, outbound: true);
    } catch (_) {
      throw const DeviceLinkException(
          'Cannot reach the other device. Check its address and use matching versions.',
          'network');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<void> _serveFrame(
      _Channel channel, int n, String op, Map<String, dynamic> packet) async {
    final request = _Inbound.frame(channel, n);
    final generation = channel.generation;
    final remote = channel.remote;
    if (generation != _generation ||
        channel.closed ||
        _inflight >= DeviceLink._maxInflight ||
        !_rateAllowed(remote.address)) {
      channel.close();
      return;
    }
    ++_inflight;
    var authenticated = false;
    void accepted() {
      authenticated = true;
      channel.touch();
    }

    try {
      if (op == 'offer') {
        await _acceptOffer(channel, packet, request);
        accepted();
      } else {
        await _dispatch(request, packet, remote, generation, accepted,
            '${DeviceLink._pathPrefix}$op');
      }
    } catch (_) {
      await DeviceLink._reject(request, HttpStatus.badRequest);
    } finally {
      if (!authenticated) _rates[remote.address]?.failures++;
      --_inflight;
    }
  }

  void _lost(_Channel channel) {
    _channels.remove(channel);
    if (_generation != channel.generation) return;
    var changed = false;
    if (_attempt?.channel == channel) {
      _attempt = null;
      changed = true;
    }
    for (final session in _sessions.values.toList()) {
      if (session.channel == channel) {
        session.active = false;
        _sessions.remove(session.peer.id);
        changed = true;
      }
    }
    if (changed) {
      _message = 'Connection closed. Reconnect or pair again.';
      _changed();
    }
  }
}

class _WaitingPhone {
  _WaitingPhone(this.target);
  final _RemoteInvitation target;
  final ready = Completer<_Channel>();
  void cancel() {
    if (!ready.isCompleted) {
      ready.completeError(
          const DeviceLinkException('Pairing cancelled.', 'cancelled'));
    }
  }
}

extension DesktopPairing on DeviceLink {
  void _stopSearch() {
    _search?.close();
    _search = null;
  }

  void _advertiseDesktop(_Invite invite) {
    _stopSearch();
    if (listeningAddress!.isLoopback) return;
    final service = DeviceRendezvous(
        local: listeningAddress!, id: invite.id, key: invite.key);
    _search = service;
    unawaited(service.search((address, port) {
      if (_invite == invite && !_dialing.contains(invite)) {
        unawaited(_offer(invite, address, port).catchError((Object _) {}));
      }
    }).catchError((Object _) {
      if (_invite == invite) {
        _message =
            'Automatic discovery unavailable. Enter the address shown on the joining phone.';
        _changed();
      }
    }));
  }

  Future<void> dialPhone(String endpoint) async {
    _expire();
    final invite = _invite;
    final parts = endpoint.trim().split(':');
    final address = InternetAddress.tryParse(parts.first);
    final port = parts.length == 2 ? int.tryParse(parts.last, radix: 10) : null;
    if (invite == null ||
        _outgoingAddress == null ||
        address == null ||
        address.address != parts.first ||
        !DeviceLink.isAllowedAddress(address) ||
        address.isLoopback != _outgoingAddress!.isLoopback ||
        port == null ||
        port <= 0 ||
        port > 65535) {
      throw const DeviceLinkException(
          'Create an invitation and enter the phone address and port.');
    }
    await _offer(invite, address, port);
  }

  Future<void> _offer(_Invite invite, InternetAddress address, int port) async {
    if (!_dialing.add(invite)) return;
    _Channel? channel;
    try {
      channel = await _dial(address, port);
      final rid = _randomId();
      final packet = await _seal(invite.key, invite.id, rid, 'desktop-offer',
          {'port': port, 'address': address.address});
      if (_invite != invite || !_now().isBefore(invite.value.expiresAt)) {
        throw const FormatException();
      }
      final response = await channel.post('offer', packet);
      final result =
          await _open(invite.key, response, invite.id, rid, 'phone-ready');
      if (result['ready'] != true) throw const FormatException();
      if (_invite == invite) _stopSearch();
    } catch (_) {
      channel?.close();
      throw const DeviceLinkException(
          'Could not reach this phone. Check the address and keep Join open.');
    } finally {
      _dialing.remove(invite);
    }
  }

  Future<_Channel> _waitForDesktop(_RemoteInvitation target) async {
    if (_server == null) {
      throw const DeviceLinkException(
          'One device must accept incoming connections. Invite from a listening device.');
    }
    final phone = _WaitingPhone(target);
    _waiting = phone;
    final service = target.address.isLoopback
        ? null
        : DeviceRendezvous(
            local: listeningAddress!, id: target.id, key: target.key);
    _message =
        'Waiting for the PC. If needed, enter ${listeningAddress!.address}:$listeningPort on the PC.';
    final remaining = target.expiresAt.difference(_now());
    final ready = phone.ready.future.timeout(remaining, onTimeout: () {
      throw const DeviceLinkException(
          'Invitation expired. Create a new code and try the phone address on the PC.',
          'expired');
    });
    _changed();
    try {
      if (service != null) {
        unawaited(service
            .answer(target.address, listeningPort!)
            .catchError((Object _) {
          if (_waiting == phone) {
            _message =
                'Enter ${listeningAddress!.address}:$listeningPort on the PC to connect.';
            _changed();
          }
        }));
      }
      return await ready;
    } finally {
      service?.close();
      if (_waiting == phone) _waiting = null;
    }
  }

  Future<void> _acceptOffer(
      _Channel channel, Map<String, dynamic> packet, _Inbound request) async {
    final waiting = _waiting;
    if (waiting == null ||
        channel.outbound ||
        channel.remote != waiting.target.address ||
        packet['id'] != waiting.target.id) {
      throw const FormatException();
    }
    final target = waiting.target;
    final rid = DeviceLink._id(packet['request']);
    final args =
        await _open(target.key, packet, target.id, rid, 'desktop-offer');
    final response =
        await _seal(target.key, target.id, rid, 'phone-ready', {'ready': true});
    if (_waiting != waiting ||
        channel.closed ||
        waiting.ready.isCompleted ||
        args['port'] != listeningPort ||
        args['address'] != listeningAddress?.address ||
        !_now().isBefore(target.expiresAt)) {
      throw const FormatException();
    }
    await DeviceLink._reply(request, response);
    if (_waiting == waiting && !waiting.ready.isCompleted && !channel.closed) {
      waiting.ready.complete(channel);
    }
  }
}
