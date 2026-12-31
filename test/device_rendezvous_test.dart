// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_amp/services/device_rendezvous.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = 'aBCdEf1234567890_-abcd';
  final keyBytes = List<int>.filled(32, 217);
  final key = SecretKey(keyBytes);
  final pc = InternetAddress('192.168.3.7');
  final phone = InternetAddress('192.168.3.8');
  final other = InternetAddress('192.168.3.9');
  const udp = 53117;
  const tcp = 47321;
  const service = RendezvousPackets.udpPort;
  Datagram packet(List<int> data, InternetAddress address, int port) =>
      Datagram(Uint8List.fromList(data), address, port);

  late RendezvousPackets desktop;
  late RendezvousPackets mobile;
  late List<int> query;
  late List<int> response;

  setUp(() async {
    desktop = RendezvousPackets(id, key);
    mobile = RendezvousPackets(id, key);
    query = await desktop.query(pc, udp);
    response = (await mobile.reply(packet(query, pc, udp), pc, phone, tcp))!;
  });

  test('only challenge, port and authenticators cross the wire', () async {
    expect(query, hasLength(16 + 32));
    expect(response, hasLength(2 + 32));
    for (final data in [query, response]) {
      expect(data, isNot(containsAllInOrder(keyBytes)));
      expect(data, isNot(containsAllInOrder(ascii.encode(id))));
    }
    final reply = packet(response, phone, service);
    expect(await desktop.accept(reply, pc, udp), tcp);
    expect(await desktop.accept(reply, pc, udp), isNull);
    final next = await desktop.query(pc, udp);
    expect(next, isNot(query));
    expect(await desktop.accept(reply, pc, udp), isNull);
    final retry = await mobile.reply(packet(next, pc, udp), pc, phone, 65535);
    expect(
        await desktop.accept(packet(retry!, phone, service), pc, udp), 65535);
  });

  test('the phone requires the invited desktop, UDP source and proof',
      () async {
    for (final invalid in [
      packet(query, other, udp),
      packet(query, pc, udp + 1),
      packet(query, pc, 0),
      packet(response, pc, udp),
      packet([...query, 0], pc, udp),
      packet(query.sublist(1), pc, udp),
      packet([...query]..[0] ^= 1, pc, udp),
      packet([...query]..[47] ^= 1, pc, udp),
    ]) {
      expect(await mobile.reply(invalid, pc, phone, tcp), isNull);
    }
    final valid = packet(query, pc, udp);
    for (final mismatch in [
      RendezvousPackets('b${id.substring(1)}', key),
      RendezvousPackets(id, SecretKey(List.filled(32, 42))),
    ]) {
      expect(await mismatch.reply(valid, pc, phone, tcp), isNull);
    }
    expect(await mobile.reply(valid, pc, pc, tcp), isNull);
    expect(await mobile.reply(valid, pc, phone, 0), isNull);
    expect(await mobile.reply(valid, pc, phone, 65536), isNull);
  });

  test('responses bind both endpoints and cannot redirect the desktop',
      () async {
    for (final invalid in [
      packet(response, other, service),
      packet(response, pc, service),
      packet(response, phone, service + 1),
      packet(query, phone, service),
      packet([...response, 0], phone, service),
      packet(response.sublist(1), phone, service),
      packet([...response]..[1] ^= 1, phone, service),
      packet([...response]..[33] ^= 1, phone, service),
    ]) {
      expect(await desktop.accept(invalid, pc, udp), isNull);
    }
    final valid = packet(response, phone, service);
    expect(await desktop.accept(valid, other, udp), isNull);
    expect(await desktop.accept(valid, pc, udp + 1), isNull);
    expect(await desktop.accept(valid, pc, udp), tcp);
  });

  DeviceRendezvous create(InternetAddress local) =>
      DeviceRendezvous(local: local, id: id, key: key);

  test(
      'reject invalid invitations, non-private addresses and bad ports before binding',
      () async {
    expect(() => RendezvousPackets('bad', key), throwsFormatException);
    for (final host in [
      '0.0.0.0',
      '127.0.0.1',
      '8.8.8.8',
      '172.15.255.255',
      '172.32.0.1',
      '169.254.0.1',
      '239.255.81.54',
      '::1',
      '::ffff:192.168.1.1',
    ]) {
      final address = InternetAddress(host);
      expect(() => create(address), throwsFormatException);
      await expectLater(
          create(phone).answer(address, tcp), throwsFormatException);
    }
    await expectLater(create(phone).answer(phone, tcp), throwsFormatException);
    await expectLater(create(phone).answer(pc, 0), throwsFormatException);
    await expectLater(create(phone).answer(pc, 65536), throwsFormatException);
  });

  test('close is idempotent and stops an answer during interface lookup',
      () async {
    final device = create(phone);
    final startup = device.answer(pc, tcp);
    final duplicate = device.answer(pc, tcp);
    device.close();
    device.close();
    await expectLater(duplicate, throwsStateError);
    await startup;
    await expectLater(
        device.search((_, __) => fail('closed')), throwsStateError);
    await expectLater(device.answer(pc, tcp), throwsStateError);
  });
}
