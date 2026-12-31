// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/services/device_discovery.dart';
import 'package:cross_amp/services/device_link_feature.dart';
import 'package:cross_amp/ui/device_link_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String _encode(List<int> data) => base64Url.encode(data).replaceAll('=', '');
String _code(int expires,
    {String host = '192.168.3.8', int version = 1, int port = 8512}) {
  final bytes = utf8.encode(jsonEncode({
    'v': version,
    'address': host,
    'port': port,
    'id': _encode(List.filled(16, 29)),
    'key': _encode(List.filled(32, 217)),
    'expires': expires,
  }));
  return 'crossamp-link:${_encode(bytes)}';
}

void main() {
  int expiry() => DateTime.now().millisecondsSinceEpoch + 90000;
  Datagram packet(List<int> data, [String source = '192.168.3.8']) =>
      Datagram(Uint8List.fromList(data), InternetAddress(source), 34512);

  test('a discovery packet carries only public invitation metadata', () {
    final code = _code(expiry());
    final (target, key) = NearbyInvitation.read(code);
    final bytes = target.beacon();
    expect(ascii.decode(bytes), isNot(contains(key)));
    final received = NearbyInvitation.decode(packet(bytes))!;
    expect(received.locator, hasLength(6));
    expect(received.complete(key), code);
    expect(() => received.complete(received.locator), throwsFormatException);
    expect(
        NearbyInvitation.decode(packet(bytes, '192.168.3.9'))!.address.address,
        '192.168.3.9');
  });

  test('outgoing-only QR and nearby invitations use version 2 and zero port',
      () {
    final expires = expiry();
    final code = _code(expires, version: 2, port: 0);
    final (target, key) = NearbyInvitation.read(code);
    expect(target.outboundOnly, isTrue);
    expect(target.label, isNot(contains(':0')));
    final bytes = target.beacon();
    final beacon = ascii.decode(bytes);
    expect(beacon, startsWith('CrossAmp/2 0 '));
    expect(beacon, isNot(contains(key)));
    expect(NearbyInvitation.decode(packet(bytes))!.complete(key), code);
    for (final (version, port) in [(1, 0), (2, 1), (2, -1), (3, 0), (3, 1)]) {
      expect(
          () => NearbyInvitation.read(
              _code(expires, version: version, port: port)),
          throwsFormatException);
      final wrong =
          beacon.replaceFirst('CrossAmp/2 0 ', 'CrossAmp/$version $port ');
      expect(NearbyInvitation.decode(packet(ascii.encode(wrong))), isNull);
    }
  });

  test('reject public, loopback, malformed and stale invitations and beacons',
      () {
    final bytes = NearbyInvitation.read(_code(expiry())).$1.beacon();
    for (final host in ['0.0.0.0', '127.0.0.1', '8.8.8.8', '::1']) {
      expect(NearbyInvitation.decode(packet(bytes, host)), isNull);
      expect(() => NearbyInvitation.read(_code(expiry(), host: host)),
          throwsFormatException);
    }
    for (final code in [
      'https://example.org/',
      _code(0),
      _code(expiry() + 120000)
    ]) {
      expect(() => NearbyInvitation.read(code), throwsFormatException);
    }
    for (final data in [
      List.filled(65, 65),
      [255, 254],
      [...bytes, 32],
      ascii.encode(ascii.decode(bytes).replaceFirst('8512', '99999')),
      ascii.encode(ascii.decode(bytes).replaceFirst(RegExp(r'\d+$'), '1')),
    ]) {
      expect(NearbyInvitation.decode(packet(data)), isNull);
    }
  });

  testWidgets('Windows defaults to outgoing only and can dial a waiting phone',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final expires = expiry();
    const host = '192.168.3.8';
    const endpoint = '192.168.3.7:54321';
    final calls = <String>[];
    bool enabled = false;
    final feature = DeviceLinkFeature(request: (operation, args) async {
      if (operation == 'dialPhone') {
        calls.add(args['endpoint'] as String);
        if (calls.last != endpoint) throw const FormatException();
      }
      return {
        'snapshot': {
          if (enabled) ...{
            'isListening': true,
            'listeningAddress': host,
            'listeningPort': 0,
            'invitation': {
              'code': _code(expires, version: 2, port: 0),
              'expiresAt': expires,
            },
          }
        }
      };
    });
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    try {
      await tester.pumpWidget(MaterialApp(
          home: CrossAmpFeatureScope(
              mobile: true, child: DeviceLinkPage(feature: feature))));
      await tester.pumpAndSettle();
      await tap('Advanced network settings');
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isFalse);
      await tap('Allow incoming connections');
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isTrue);
      enabled = true;
      await feature.refresh();
      await tester.pumpAndSettle();
      expect(find.textContaining('$host:0'), findsNothing);
      expect(find.textContaining('Enabled on $host · Outgoing only'),
          findsOneWidget);
      expect(find.bySemanticsLabel('Private pairing QR code'), findsOneWidget);
      await tap('Phone still waiting?');
      await tester.enterText(find.byType(TextField), 'bad');
      await tap('Connect to phone');
      expect(find.textContaining('Check the address and port'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' $endpoint ');
      await tap('Connect to phone');
      expect(calls, ['bad', endpoint]);
      expect(find.textContaining('Check the address and port'), findsNothing);
      await tap('Join');
      expect(find.text('Find nearby'), findsNothing);
      await tester.enterText(find.byType(TextField),
          _code(expires, host: '192.168.3.9', version: 2, port: 0));
      await tap('Connect and wait for approval');
      expect(find.textContaining('Both PCs are outgoing only'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      feature.dispose();
    }
  });

  for (final android in [true, false]) {
    testWidgets(
        android
            ? 'Android scan fills only and supports explicit role choice'
            : 'Windows invitation stays private and manual join requires a valid code',
        (tester) async {
      debugDefaultTargetPlatformOverride =
          android ? TargetPlatform.android : TargetPlatform.windows;
      tester.view.physicalSize = const Size(320, 620);
      tester.view.devicePixelRatio = 1;
      final expires = expiry();
      final code =
          android ? _code(expires, version: 2, port: 0) : _code(expires);
      String? invite;
      final calls = <Map<String, dynamic>>[];
      final feature = DeviceLinkFeature(request: (operation, args) async {
        if (operation == 'createInvitation') {
          invite = _code(expires, host: '192.168.3.7');
        }
        if (operation == 'connect') calls.add(args);
        return {
          'snapshot': {
            'isListening': true,
            'listeningAddress': '192.168.3.7',
            'listeningPort': 8512,
            if (android && calls.isNotEmpty) ...{
              'isConnecting': true,
              'linkMessage': 'Waiting for the PC · 192.168.3.7:8512',
            },
            if (invite != null)
              'invitation': {'code': invite, 'expiresAt': expires},
          }
        };
      });
      const scanner = MethodChannel('crossamp/android');
      String scanned = 'https://example.org/';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(scanner,
          (call) async {
        expect(call.method, 'scanInvitation');
        return scanned;
      });
      Future<void> tap(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      try {
        await tester.pumpWidget(MaterialApp(
            home: CrossAmpFeatureScope(
                mobile: true, child: DeviceLinkPage(feature: feature))));
        await tester.pumpAndSettle();
        if (android) {
          await tap('Scan invitation');
          expect(
              tester.widget<TextField>(find.byType(TextField)).controller!.text,
              isEmpty);
          scanned = code;
          await tap('Scan invitation');
          expect(
              tester.widget<TextField>(find.byType(TextField)).controller!.text,
              code);
          expect(
              tester
                  .widget<ChoiceChip>(
                      find.widgetWithText(ChoiceChip, 'Controller'))
                  .selected,
              isTrue);
          await tap('Player');
        } else {
          await tap('Create invitation (2 minutes)');
          expect(
              find.bySemanticsLabel('Private pairing QR code'), findsOneWidget);
          expect(
              tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
              isFalse);
          expect(find.text(invite!), findsNothing);
          await tap('Join');
          await tester.enterText(find.byType(TextField), invite!);
          await tap('Connect and wait for approval');
          await tester.enterText(find.byType(TextField), code);
          await tap('Controller');
        }
        expect(calls, isEmpty);
        await tap('Connect and wait for approval');
        expect(calls.single['code'], code);
        expect(calls.single['controller'], !android);
        if (android) {
          expect(find.text('Waiting for the PC · 192.168.3.7:8512'),
              findsOneWidget);
          expect(find.text('Cancel pairing'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(scanner, null);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        debugDefaultTargetPlatformOverride = null;
        feature.dispose();
      }
    });
  }
}
