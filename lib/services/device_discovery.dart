// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'device_link.dart';

bool _private(InternetAddress address) =>
    !address.isLoopback && DeviceLink.isAllowedAddress(address);

/// The public envelope of a pending invitation. A beacon is untrusted and
/// cannot be used to connect until the user supplies the separate private key.
class NearbyInvitation {
  NearbyInvitation._(this.address, this.port, this._id, this.expires);

  final InternetAddress address;
  final int port;
  final String _id;
  final int expires;

  String get locator => _id.substring(0, 6);
  String get label => '$locator · ${address.address}:$port';
  bool get expired => expires <= DateTime.now().millisecondsSinceEpoch;

  static const _prefix = 'crossamp-link:';

  static NearbyInvitation _parse(
      Object? host, Object? port, Object? id, Object? expires) {
    final address = host is String ? InternetAddress.tryParse(host) : null;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (address == null ||
        address.address != host ||
        !_private(address) ||
        port is! int ||
        port < 1 ||
        port > 65535 ||
        id is! String ||
        !RegExp(r'^[\w-]{22}$').hasMatch(id) ||
        expires is! int ||
        expires <= now ||
        expires > now + 125000) {
      throw const FormatException();
    }
    return NearbyInvitation._(address, port, id, expires);
  }

  /// Parse the display fields only. DeviceLink still validates the full
  /// invitation, identity and permissions on every connection attempt.
  static (NearbyInvitation, String) read(String code) {
    if (code.length > 2048 || !code.startsWith(_prefix)) {
      throw const FormatException();
    }
    final encoded = code.substring(_prefix.length);
    final data =
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(encoded))));
    if (data is! Map || data['v'] != 1) throw const FormatException();
    final key = data['key'];
    if (key is! String || !RegExp(r'^[\w-]{43}$').hasMatch(key)) {
      throw const FormatException();
    }
    return (
      _parse(data['address'], data['port'], data['id'], data['expires']),
      key
    );
  }

  String complete(String key) {
    if (expired || !RegExp(r'^[\w-]{43}$').hasMatch(key)) {
      throw const FormatException();
    }
    return _prefix +
        base64Url
            .encode(utf8.encode(jsonEncode({
              'v': 1,
              'address': address.address,
              'port': port,
              'id': _id,
              'key': key,
              'expires': expires,
            })))
            .replaceAll('=', '');
  }

  // The random public invitation ID also appears in the transport header.
  List<int> beacon() => ascii.encode('CrossAmp/1 $port $_id $expires');

  static NearbyInvitation? decode(Datagram packet) {
    if (packet.data.length > 64 || !_private(packet.address)) return null;
    try {
      final parts = ascii.decode(packet.data).split(' ');
      if (parts.length != 4 || parts.first != 'CrossAmp/1') return null;
      return _parse(packet.address.address, int.tryParse(parts[1], radix: 10),
          parts[2], int.tryParse(parts[3], radix: 10));
    } on FormatException {
      return null;
    }
  }
}

/// Explicit, one-hop discovery on a single private interface. A search is
/// passive, never responds to a packet and never opens a wildcard listener.
class DeviceDiscovery {
  static final _group = InternetAddress('239.255.81.53');
  static const _port = 48453;
  static const _android = MethodChannel('crossamp/android');

  RawDatagramSocket? _socket;
  Timer? _timer;
  Timer? _deadline;
  bool _closed = false;
  bool _locked = false;

  Future<void> start(
    InternetAddress local, {
    NearbyInvitation? announce,
    required void Function(NearbyInvitation) found,
    required void Function(bool failed) finished,
  }) async {
    void stop(bool failed) {
      if (_closed) return;
      close();
      finished(failed);
    }

    try {
      if (!_private(local) ||
          (announce != null && announce.address.address != local.address)) {
        throw const FormatException();
      }
      final search = announce == null;
      final networks =
          await NetworkInterface.list(type: InternetAddressType.IPv4);
      final network = networks.firstWhere(
          (n) => n.addresses.any((a) => a.address == local.address));
      if (_closed) return;
      final socket = await RawDatagramSocket.bind(
          search && !Platform.isWindows ? _group : local, search ? _port : 0,
          reuseAddress: false);
      if (_closed) {
        socket.close();
        return;
      }
      _socket = socket;
      socket.writeEventsEnabled = false;
      socket.listen((event) {
        if (event != RawSocketEvent.read || _closed) return;
        final packet = socket.receive();
        if (packet == null ||
            !search ||
            packet.address.address == local.address) {
          return;
        }
        final candidate = NearbyInvitation.decode(packet);
        if (candidate != null) found(candidate);
      }, onError: (Object _) => stop(true), onDone: () => stop(true));

      if (announce == null) {
        if (Platform.isAndroid) {
          _locked = true;
          await _android.invokeMethod<void>('discoveryLock', true);
          if (_closed) return;
        }
        socket.joinMulticast(_group, network);
        _deadline = Timer(const Duration(seconds: 12), () => stop(false));
      } else {
        socket
          ..readEventsEnabled = false
          ..multicastHops = 1
          ..setRawOption(RawSocketOption(RawSocketOption.levelIPv4,
              RawSocketOption.IPv4MulticastInterface, local.rawAddress));
        final bytes = announce.beacon();
        void send() {
          if (announce.expired) return stop(false);
          try {
            socket.send(bytes, _group, _port);
          } on SocketException {
            stop(true);
          }
        }

        _timer = Timer.periodic(const Duration(seconds: 2), (_) => send());
        send();
      }
    } catch (_) {
      stop(true);
    }
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    _deadline?.cancel();
    _socket?.close();
    if (_locked) {
      _locked = false;
      unawaited(_android
          .invokeMethod<void>('discoveryLock', false)
          .catchError((Object _) {}));
    }
  }
}
