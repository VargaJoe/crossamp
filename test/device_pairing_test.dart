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
String _code(int expires, {String host = '192.168.3.8'}) {
  final bytes = utf8.encode(jsonEncode({
    'v': 1,
    'address': host,
    'port': 8512,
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
      final code = _code(expires);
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
