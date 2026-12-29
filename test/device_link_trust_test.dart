// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/device_trust_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements DeviceTrustStore {
  String? data;
  bool fail = false;
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String? value) async {
    if (fail) throw const FileSystemException();
    data = value;
  }
}

void main() {
  final links = <DeviceLink>[];
  late _Store left, right;
  late DeviceLink host, join;
  final ip = InternetAddress.loopbackIPv4;
  DeviceLink device(_Store store, String name) {
    final link = DeviceLink(
        deviceName: name,
        trustStore: store,
        onRequest: (_, op, args, allowed) async =>
            {'name': name, 'active': allowed()});
    links.add(link);
    return link;
  }

  Future<void> until(bool Function() check) async {
    for (var i = 0; i < 400 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(check(), isTrue);
  }

  setUp(() async {
    left = _Store();
    right = _Store();
    host = device(left, 'Player');
    join = device(right, 'Controller');
    await host.start(ip);
    await join.start(ip);
    final pairing = join.connect(host.createInvitation().code,
        permissions: {DeviceLinkPermission.control});
    await until(() => host.pending.isNotEmpty);
    await host.approve(host.pending.single.id);
    await pairing;
  });
  tearDown(() async {
    for (final link in links) {
      await link.stop();
      link.dispose();
    }
    links.clear();
  });

  test(
      'saving is bilateral, fresh traffic keys retain only approved permissions',
      () async {
    final peer = host.peers.single;
    expect(left.data, isNull);
    expect(right.data, isNull);
    await host.remember(peer.id);
    await join.remember(peer.id);
    final secret = jsonDecode(left.data!).single['secret'];
    expect(jsonEncode(join.savedDevices), isNot(contains(secret)));
    expect(join.savedDevices.single['auto'], false);
    await host.stop();
    await join.stop();
    host = device(left, 'New player');
    join = device(right, 'Controller');
    await join.loadTrust();
    expect(join.isListening, isFalse);
    await host.start(ip);
    await join.start(ip);
    expect(host.peers, isEmpty);
    await join.reconnect(peer.id);
    final resumed = host.peers.single;
    expect(resumed.permissions, {DeviceLinkPermission.control});
    expect(resumed.id, isNot(peer.id));
    expect(resumed.fingerprint, isNot(peer.fingerprint));
    expect(resumed.fingerprint, join.peers.single.fingerprint);
    expect(resumed.localController, peer.localController);
    expect((await join.call(resumed.id, 'state', {}))['active'], true);
    await host.forget(peer.id);
    expect(left.data, isNull);
    expect(right.data, isNull);
    expect(join.peers, isEmpty);
    expect(host.peers, isEmpty);
  });

  test('only saving the joining side never grants unattended access', () async {
    final id = join.peers.single.id;
    await join.remember(id);
    await join.stop();
    await join.start(ip);
    await expectLater(join.reconnect(id), throwsA(isA<DeviceLinkException>()));
    expect(join.peers, isEmpty);
    await join.forget(id);
    expect(right.data, isNull);
  });

  test(
      'opt-in auto reconnect replaces a stale peer and stops after offline revocation',
      () async {
    final id = host.peers.single.id;
    await host.remember(id);
    await join.remember(id);
    await join.setAuto(id, true);
    await join.stop();
    join = device(right, 'Controller');
    await join.start(ip);
    await until(() => join.peers.isNotEmpty);
    expect(host.peers.single.id, isNot(id));
    await host.stop();
    await host.forget(id);
    await join.stop();
    await join.setAuto(id, false);
    await host.start(ip);
    await join.start(ip);
    await expectLater(join.reconnect(id), throwsA(isA<DeviceLinkException>()));
    expect(host.peers, isEmpty);
  });

  test('a failed delete revokes locally and requires explicit storage recovery',
      () async {
    final id = host.peers.single.id;
    await host.remember(id);
    left.fail = true;
    await expectLater(host.forget(id), throwsA(isA<DeviceLinkException>()));
    expect(host.storageError, true);
    expect(host.peers, isEmpty);
    expect(host.savedDevices, isEmpty);
    left.fail = false;
    await host.clearTrust();
    expect(host.isListening, false);
    expect(host.storageError, false);
    expect(left.data, isNull);
  });
}
