// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:io';
import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/device_trust_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements DeviceTrustStore {
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String? value) async {
    data = value;
  }
}

Future<void> until(bool Function() check) async {
  for (int i = 0; i < 300 && !check(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(check(), isTrue);
}

void main() {
  final ip = InternetAddress.loopbackIPv4;
  late DeviceLink desktop, phone;
  final stores = <_Store>[];
  DeviceLink device(String name, _Store store) => DeviceLink(
      deviceName: name,
      trustStore: store,
      onRequest: (_, op, args, valid) async =>
          {'name': name, 'args': args, 'valid': valid()});
  Future<void> start() async {
    desktop = device('PC', stores.first);
    phone = device('Phone', stores.last);
    await desktop.start(ip, outboundOnly: true);
    await phone.start(ip, outboundOnly: false);
  }

  setUp(() async {
    stores
      ..clear()
      ..addAll([_Store(), _Store()]);
    await start();
  });
  tearDown(() async {
    await desktop.stop();
    await phone.stop();
    desktop.dispose();
    phone.dispose();
  });
  Future<void> pair() async {
    final pairing =
        phone.connect(desktop.createInvitation().code, asController: true);
    await until(() => phone.message.contains('Waiting for the PC'));
    await desktop.dialPhone('127.0.0.1:${phone.listeningPort}');
    await until(() => desktop.pending.isNotEmpty);
    expect(desktop.peers, isEmpty);
    await desktop.approve(desktop.pending.single.id);
    await pairing;
  }

  test(
      'outgoing-only QR inviter approves the phone and uses one channel in both directions',
      () async {
    expect(desktop.listeningPort, 0);
    await pair();
    final id = desktop.peers.single.id;
    expect(phone.peers.single.localController, isTrue);
    expect(phone.peers.single.port, 0);
    expect(phone.peers.single.fingerprint, desktop.peers.single.fingerprint);
    final responses = await Future.wait([
      for (var i = 0; i < 4; i++) phone.call(id, 'state', {'i': i}),
      desktop.call(id, 'state', {'large': 'a' * 350000}),
    ]);
    expect(responses.first['name'], 'PC');
    expect(responses.last['name'], 'Phone');
    expect(responses.last['args']['large'].length, 350000);
    await phone.revoke(id);
    await until(() => desktop.peers.isEmpty);
  });
  test(
      'outbound saved desktop reconnects without exposing a port and keeps roles',
      () async {
    await pair();
    final id = desktop.peers.single.id;
    await desktop.remember(id);
    await phone.remember(id);
    expect(desktop.savedDevices.single['client'], true);
    expect(phone.savedDevices.single['client'], false);
    await desktop.stop();
    await until(() => phone.peers.isEmpty);
    await phone.stop();
    desktop.dispose();
    phone.dispose();
    await start();
    await desktop.reconnect(id);
    expect(phone.peers.single.localController, isTrue);
    expect(
        (await phone.call(phone.peers.single.id, 'state', {}))['name'], 'PC');
    await desktop.revoke(desktop.peers.single.id);
    await until(() => phone.savedDevices.isEmpty);
  });
  test('outgoing desktop can also join a phone invitation', () async {
    final pairing = desktop.connect(phone.createInvitation().code);
    await until(() => phone.pending.isNotEmpty);
    await phone.approve(phone.pending.single.id);
    await pairing;
    expect(
        (await phone.call(phone.peers.single.id, 'state', {}))['name'], 'PC');
  });
  test('cancel before discovery leaves no approvable request', () async {
    final pending = phone.connect(desktop.createInvitation().code);
    await until(() => phone.message.contains('Waiting for the PC'));
    phone.cancelConnect();
    await expectLater(pending, throwsA(isA<DeviceLinkException>()));
    await expectLater(desktop.dialPhone('127.0.0.1:${phone.listeningPort}'),
        throwsA(isA<DeviceLinkException>()));
    expect(desktop.pending, isEmpty);
  });
  test('denial closes the duplex attempt and a new code is usable', () async {
    final rejected = phone.connect(desktop.createInvitation().code);
    final checked = expectLater(
        rejected,
        throwsA(isA<DeviceLinkException>()
            .having((e) => e.code, 'code', 'denied')));
    await until(() => phone.message.contains('Waiting for the PC'));
    await desktop.dialPhone('127.0.0.1:${phone.listeningPort}');
    await until(() => desktop.pending.isNotEmpty);
    desktop.deny(desktop.pending.single.id);
    await checked;
    expect(desktop.peers, isEmpty);
    await pair();
    expect(desktop.peers, hasLength(1));
  });

  test('closing a pending channel prevents late approval', () async {
    final pairing = phone.connect(desktop.createInvitation().code);
    final checked = expectLater(pairing, throwsA(isA<DeviceLinkException>()));
    await until(() => phone.message.contains('Waiting for the PC'));
    await desktop.dialPhone('127.0.0.1:${phone.listeningPort}');
    await until(() => desktop.pending.isNotEmpty);
    final id = desktop.pending.single.id;
    await phone.stop();
    await checked;
    await until(() => desktop.pending.isEmpty);
    await expectLater(desktop.approve(id), throwsA(isA<DeviceLinkException>()));
    expect(desktop.peers, isEmpty);
  });

  test('a second outgoing-only device cannot pair without a listener',
      () async {
    await phone.stop();
    await phone.start(ip, outboundOnly: true);
    await expectLater(phone.connect(desktop.createInvitation().code),
        throwsA(isA<DeviceLinkException>()));
    expect(desktop.pending, isEmpty);
    expect(phone.isConnecting, isFalse);
  });
}
