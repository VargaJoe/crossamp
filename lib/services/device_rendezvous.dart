// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';

bool _private(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final b = address.rawAddress;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168);
}

bool _validPort(int port) => port > 0 && port <= 65535;

/// One invitation, one outstanding challenge. The only wire fields are
/// challenge + MAC (query) or big-endian TCP port + MAC (reply). Both peers
/// independently supply the invitation ID and observed UDP endpoints.
class RendezvousPackets {
  RendezvousPackets(this._id, this._key) {
    if (!RegExp(r'^[\w-]{22}$').hasMatch(_id)) {
      throw const FormatException('Invalid invitation ID.');
    }
  }

  static const udpPort = 48454;
  static const _challengeSize = 16;
  static const _macSize = 32;
  final String _id;
  final SecretKey _key;
  final _hmac = Hmac.sha256();
  final _random = Random.secure();
  List<int>? _challenge;

  Future<Mac> _sign(String context, List<int> challenge) => _hmac.calculateMac([
        ...ascii.encode('CrossAmp/rendezvous/1 $_id $context '),
        ...challenge,
      ], secretKey: _key);

  Future<List<int>> query(InternetAddress desktop, int udp) async {
    if (!_private(desktop) || !_validPort(udp)) throw const FormatException();
    final challenge =
        List.generate(_challengeSize, (_) => _random.nextInt(256));
    _challenge = challenge;
    final mac = await _sign('query ${desktop.address} $udp', challenge);
    return [...challenge, ...mac.bytes];
  }

  Future<List<int>?> reply(Datagram packet, InternetAddress desktop,
      InternetAddress phone, int tcp) async {
    if (packet.data.length != _challengeSize + _macSize ||
        packet.address != desktop ||
        !_private(desktop) ||
        !_validPort(packet.port) ||
        !_private(phone) ||
        phone == desktop ||
        !_validPort(tcp)) {
      return null;
    }
    final challenge = packet.data.sublist(0, _challengeSize);
    final endpoint = '${desktop.address} ${packet.port}';
    final expected = await _sign('query $endpoint', challenge);
    if (expected != Mac(packet.data.sublist(_challengeSize))) return null;
    final mac = await _sign(
        'reply $endpoint ${phone.address} $udpPort $tcp', challenge);
    return [tcp >> 8, tcp & 255, ...mac.bytes];
  }

  Future<int?> accept(Datagram packet, InternetAddress desktop, int udp) async {
    final challenge = _challenge;
    if (challenge == null ||
        packet.data.length != 2 + _macSize ||
        packet.port != udpPort ||
        !_private(packet.address) ||
        packet.address == desktop ||
        !_private(desktop) ||
        !_validPort(udp)) {
      return null;
    }
    final tcp = packet.data[0] * 256 + packet.data[1];
    if (!_validPort(tcp)) return null;
    final expected = await _sign(
        'reply ${desktop.address} $udp ${packet.address.address} $udpPort $tcp',
        challenge);
    if (expected != Mac(packet.data.sublist(2)) ||
        !identical(challenge, _challenge)) {
      return null;
    }
    _challenge = null;
    return tcp;
  }
}

/// A desktop sends from an ephemeral UDP socket. Only the phone joins the
/// multicast group. The invitation owner closes this on expiry or cancellation.
final class DeviceRendezvous {
  DeviceRendezvous({
    required InternetAddress local,
    required String id,
    required SecretKey key,
  })  : _local = local,
        _packets = RendezvousPackets(id, key) {
    if (!_private(local)) throw const FormatException('Private IPv4 required.');
  }

  static final _group = InternetAddress('239.255.81.54');
  static const _port = RendezvousPackets.udpPort;
  static const _android = MethodChannel('crossamp/android');
  final InternetAddress _local;
  final RendezvousPackets _packets;
  final _sockets = <RawDatagramSocket>[];
  Timer? _timer;
  bool _started = false;
  bool _closed = false;
  bool _locked = false;

  Future<RawDatagramSocket?> _bind(InternetAddress address, int port) async {
    final socket =
        await RawDatagramSocket.bind(address, port, reuseAddress: false);
    if (_closed) {
      socket.close();
      return null;
    }
    _sockets.add(socket);
    socket.writeEventsEnabled = false;
    return socket;
  }

  void _listen(
      RawDatagramSocket socket, Future<void> Function(Datagram) handle) {
    var busy = false;
    socket.listen((event) {
      if (_closed || event != RawSocketEvent.read) return;
      try {
        final packet = socket.receive();
        if (packet == null || busy) return;
        busy = true;
        unawaited(handle(packet)
            .catchError((Object _) => close())
            .whenComplete(() => busy = false));
      } on SocketException {
        close();
      }
    }, onError: (Object _) => close(), onDone: close);
  }

  void _begin() {
    if (_closed || _started) throw StateError('Rendezvous already used.');
    _started = true;
  }

  Future<void> search(
      void Function(InternetAddress address, int port) onFound) async {
    _begin();
    try {
      final socket = await _bind(_local, 0);
      if (socket == null || _closed) return;
      final udp = socket.port;
      socket
        ..multicastHops = 1
        ..setRawOption(RawSocketOption(RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface, _local.rawAddress));
      _listen(socket, (packet) async {
        final tcp = await _packets.accept(packet, _local, udp);
        if (!_closed && tcp != null) onFound(packet.address, tcp);
      });

      Future<void> send() async {
        final bytes = await _packets.query(_local, udp);
        if (_closed) return;
        socket.send(bytes, _group, _port);
        _timer = Timer(const Duration(seconds: 1), () {
          unawaited(send().catchError((Object _) => close()));
        });
      }

      await send();
    } catch (_) {
      if (_closed) return;
      close();
      rethrow;
    }
  }

  Future<void> answer(InternetAddress desktop, int port) async {
    _begin();
    try {
      if (!_private(desktop) || desktop == _local || !_validPort(port)) {
        throw const FormatException('Invalid rendezvous endpoint.');
      }
      final networks =
          await NetworkInterface.list(type: InternetAddressType.IPv4);
      if (_closed) return;
      final network = networks.firstWhere((n) => n.addresses.contains(_local));
      final receiver = await _bind(Platform.isWindows ? _local : _group, _port);
      if (_closed || receiver == null) return;
      // A group-bound Android socket does not pin the unicast source address.
      final sender = Platform.isWindows ? receiver : await _bind(_local, _port);
      if (_closed || sender == null) return;
      if (sender != receiver) {
        sender.readEventsEnabled = false;
        sender.listen((_) {}, onError: (Object _) => close(), onDone: close);
      }
      if (Platform.isAndroid) {
        _locked = true;
        await _android.invokeMethod<void>('discoveryLock', true);
        if (_closed) return;
      }
      receiver.joinMulticast(_group, network);
      _listen(receiver, (packet) async {
        final bytes = await _packets.reply(packet, desktop, _local, port);
        if (!_closed && bytes != null) sender.send(bytes, desktop, packet.port);
      });
    } catch (_) {
      if (_closed) return;
      close();
      rethrow;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    for (final socket in _sockets) {
      socket.close();
    }
    if (_locked) {
      _locked = false;
      unawaited(_android
          .invokeMethod<void>('discoveryLock', false)
          .catchError((Object _) {}));
    }
  }
}
