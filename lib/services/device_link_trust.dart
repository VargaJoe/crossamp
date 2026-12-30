// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

part of 'device_link.dart';

class _Trust {
  _Trust(this.id, this.name, this.address, this.port, this.listenPort,
      this.grants, this.controller, this.client, this.secret, this.auto);

  final String id, name;
  final InternetAddress address;
  final int port, listenPort;
  final Set<DeviceLinkPermission> grants;
  final bool controller, client;
  final List<int> secret;
  bool auto;
  SecretKey get key => SecretKey(secret);

  factory _Trust.parse(Map<String, dynamic> data) {
    final address = InternetAddress(data['ip'] as String);
    final grants = DeviceLink._permissions(data['grants']);
    if (!DeviceLink.isAllowedAddress(address) || grants.isEmpty) {
      throw const FormatException();
    }
    return _Trust(
        DeviceLink._id(data['id']),
        DeviceLink._name(data['name']),
        address,
        data['port'] == 0 && data['client'] == false
            ? 0
            : DeviceLink._port(data['port']),
        data['local'] == 0 && data['client'] == true
            ? 0
            : DeviceLink._port(data['local']),
        grants,
        data['controller'] as bool,
        data['client'] as bool,
        DeviceLink._keyBytes(data['secret']),
        data['auto'] as bool);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'ip': address.address,
        'port': port,
        'local': listenPort,
        'grants': DeviceLink._permissionNames(grants),
        'controller': controller,
        'client': client,
        'secret': DeviceLink._encode(secret),
        'auto': auto,
      };
}

extension DeviceTrust on DeviceLink {
  _Session? _live(String id) =>
      _sessions.values.where((s) => s.trustId == id && s.active).firstOrNull;

  // Only UI-safe metadata crosses the secondary-window boundary.
  List<Map<String, dynamic>> get savedDevices => [
        for (final t in _trusted.values)
          {
            'id': t.id,
            'name': t.name,
            'host': t.address.address,
            'client': t.client,
            'auto': t.auto,
            'peerId': _live(t.id)?.peer.id,
            'busy': _resuming.contains(t.id),
            'grants': DeviceLink._permissionNames(t.grants),
          }
      ];
  bool get storageError => _storageError;
  Future<void> loadTrust() => _loaded ??= _readTrust();
  Future<void> _readTrust() async {
    try {
      final raw = await trustStore?.read();
      if (raw == null) return;
      final data = jsonDecode(raw) as List;
      if (data.length > DeviceLink.maxPeers) throw const FormatException();
      final values = data.map((e) => _Trust.parse(DeviceLink._map(e))).toList();
      _trusted.addEntries(values.map((t) => MapEntry(t.id, t)));
    } catch (_) {
      _storageError = true;
    }
  }

  Future<void> _saveTrust() {
    final snapshot =
        _trusted.isEmpty ? null : jsonEncode(_trusted.values.toList());
    final write = _writing.then((_) => trustStore!.write(snapshot));
    _writing = write.catchError((Object _) {});
    return write.then((_) {
      _storageError = false;
      _changed();
    }, onError: (Object _) {
      _storageError = true;
      _changed();
      throw const DeviceLinkException(
          'Saved devices could not be updated. Clear saved devices before restarting.');
    });
  }

  Future<void> remember(String peerId) async {
    final s = _sessions[peerId];
    if (s == null || trustStore == null || _storageError) {
      throw const DeviceLinkException('Cannot save this device.');
    }
    if (_attempt?.session == s && !_attempt!.delivered) {
      throw const DeviceLinkException(
          'Wait for the other device to finish pairing.');
    }
    // Use a distinct key, never persist the invitation or live traffic key.
    final mac = await Hmac.sha256().calculateMac(
        utf8.encode('crossamp-resume-v1/$peerId'),
        secretKey: s.key);
    if (!s.active ||
        s.trustId != null ||
        _trusted.length >= DeviceLink.maxPeers) {
      throw const DeviceLinkException('Cannot save this device.');
    }
    final p = s.peer;
    s.trustId = peerId;
    _trusted[peerId] = _Trust(
        peerId,
        p.deviceName,
        p.address,
        p.port,
        listeningPort!,
        p.permissions,
        p.localController,
        s.channel?.outbound ?? s.initiator,
        mac.bytes,
        false);
    await _saveTrust();
  }

  Future<void> setAuto(String id, bool enabled) async {
    final t = _trusted[id];
    if (t == null || !t.client) {
      throw const DeviceLinkException('Choose a saved host.');
    }
    t.auto = enabled;
    await _saveTrust();
    if (enabled) _autoConnect(t);
  }

  Future<void> _removeTrust(String id) async {
    _challenges.remove(id);
    if (_trusted.remove(id) != null) await _saveTrust();
  }

  Future<void> forget(String id) async {
    final session = _live(id);
    if (session != null) return revoke(session.peer.id);
    await _removeTrust(id);
  }

  Future<void> clearTrust() async {
    await stop();
    await loadTrust();
    _trusted.clear();
    await _saveTrust();
  }

  bool _valid(_Trust t, int generation) =>
      isListening &&
      generation == _generation &&
      identical(_trusted[t.id], t) &&
      !_storageError;

  // A fresh challenge binds the proof to one listener lifetime. Replaying a
  // hello can solicit a challenge but cannot create or replace a session.
  Future<void> _serveResume(
      _Inbound request,
      Map<String, dynamic> packet,
      InternetAddress remote,
      int generation,
      void Function() authenticated,
      bool confirm) async {
    final t = _trusted[packet['id']];
    if (t == null || t.client || t.address != remote) {
      throw const FormatException();
    }
    final rid = DeviceLink._id(packet['request']);
    final args = await _open(
        t.key, packet, t.id, rid, confirm ? 'resume-proof' : 'resume-hello');
    if (!_valid(t, generation)) throw const FormatException();
    if (!confirm) {
      authenticated();
      final nonce = _randomId();
      _challenges[t.id] =
          (nonce: nonce, expires: _now().add(const Duration(seconds: 20)));
      await DeviceLink._reply(request,
          await _seal(t.key, t.id, rid, 'resume-challenge', {'nonce': nonce}));
      return;
    }
    final challenge = _challenges[t.id];
    if (challenge == null ||
        challenge.nonce != args['nonce'] ||
        !_now().isBefore(challenge.expires)) {
      throw const FormatException();
    }
    _challenges.remove(t.id);
    authenticated();
    final id = _randomId();
    final bytes = _bytes(32);
    final response = await _seal(t.key, t.id, rid, 'resume-ready',
        {'session': id, 'key': DeviceLink._encode(bytes)});
    await _activate(
        t,
        generation,
        id,
        bytes,
        request.channel != null && args['port'] == 0
            ? 0
            : DeviceLink._port(args['port']),
        request.channel);
    await DeviceLink._reply(request, response);
  }

  Future<void> _activate(_Trust t, int generation, String id, List<int> bytes,
      int port, _Channel? channel) async {
    final peer = await _makePeer(
        id, t.name, t.address, port, t.grants, bytes, t.controller);
    final old = _live(t.id);
    if (channel?.closed == true ||
        !_valid(t, generation) ||
        _sessions.containsKey(id) ||
        (old == null && _sessions.length >= DeviceLink.maxPeers)) {
      throw const FormatException();
    }
    if (old != null) {
      old.active = false;
      _sessions.remove(old.peer.id);
      old.channel?.close();
    }
    _sessions[id] = _Session(peer, SecretKey(bytes), t.client, channel)
      ..trustId = t.id;
    _message = 'Reconnected to ${t.name}.';
    _changed();
  }

  Future<void> reconnect(String id) async {
    _requireListener();
    final generation = _generation;
    final t = _trusted[id];
    if (t == null || !t.client || _live(id) != null || !_resuming.add(id)) {
      throw const DeviceLinkException('Choose an offline saved host.');
    }
    _changed();
    _Channel? channel;
    Future<Map<String, dynamic>> exchange(String path, String send,
        String receive, Map<String, dynamic> args) async {
      final rid = _randomId();
      final request = await _seal(t.key, id, rid, send, args);
      if (!_valid(t, generation)) throw const FormatException();
      final response =
          await _post(t.address, t.port, path, request, channel: channel);
      return _open(t.key, response, id, rid, receive);
    }

    try {
      if (_outgoingAddress != null || t.listenPort == 0) {
        channel = await _dial(t.address, t.port);
      }
      final challenge =
          await exchange('resume', 'resume-hello', 'resume-challenge', {});
      final result = await exchange('confirm', 'resume-proof', 'resume-ready', {
        'nonce': DeviceLink._id(challenge['nonce']),
        'port': listeningPort,
      });
      await _activate(t, generation, DeviceLink._id(result['session']),
          DeviceLink._keyBytes(result['key']), t.port, channel);
    } catch (_) {
      channel?.close();
      throw const DeviceLinkException(
          'Cannot reconnect. Enable linking on both devices or pair again.');
    } finally {
      _resuming.remove(id);
      _changed();
    }
  }

  void _autoConnect(_Trust t) {
    if (t.client &&
        t.auto &&
        isListening &&
        !_storageError &&
        _live(t.id) == null &&
        !_resuming.contains(t.id)) {
      unawaited(reconnect(t.id).catchError((Object _) {}));
    }
  }

  void _checkLinks() {
    for (final s in _sessions.values.toList()) {
      // An authenticated packet already proves liveness. Probing a busy
      // session can compete with media chunks for the same finite RPC budget.
      if (!s.contacted && !s.checking && s.outgoing == 0 && s.incoming == 0) {
        unawaited(_probe(s));
      }
      s.contacted = false;
    }
    for (final t in _trusted.values.toList()) {
      _autoConnect(t);
    }
  }

  Future<void> _probe(_Session s) async {
    s.checking = true;
    try {
      await _call(s, '_ping', {});
      s.missed = 0;
    } catch (_) {
      if (s.active && !s.contacted && ++s.missed >= 2) {
        s.active = false;
        _sessions.remove(s.peer.id);
        s.channel?.close();
        _message = 'Lost connection to ${s.peer.deviceName}.';
        _changed();
        final t = _trusted[s.trustId];
        if (t != null) _autoConnect(t);
      }
    } finally {
      s.checking = false;
    }
  }
}
