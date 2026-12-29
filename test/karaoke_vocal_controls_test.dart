// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';

import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/vocal_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _devices = [
  {'id': 'jack', 'name': 'Headset'},
  {'id': 'usb', 'name': 'USB microphone'},
];

Widget _host(Map<String, dynamic> state,
        Future<void> Function(String, Map<String, dynamic>) send,
        {bool mobile = true}) =>
    MaterialApp(
        home: CrossAmpFeatureScope(
      mobile: mobile,
      child: Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [
          VocalControls(state: state, send: send),
          const SizedBox(height: 1800),
        ]),
      ),
    ));

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  for (final mobile in [true, false]) {
    testWidgets(
        'explicit input, monitoring and recording in ${mobile ? 'mobile' : 'desktop'} layout',
        (tester) async {
      await tester.binding
          .setSurfaceSize(mobile ? const Size(320, 570) : const Size(720, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final calls = <Map<String, dynamic>>[];
      Future<void> show(Map<String, dynamic> state) async {
        await tester.pumpWidget(
            _host({'devices': _devices, ...state}, (op, args) async {
          calls.add({'op': op, ...args});
        }, mobile: mobile));
        await tester.pumpAndSettle();
      }

      Future<void> tap(String label) => _tap(tester, find.text(label));
      await show({});
      expect(find.text('Microphone off'), findsOneWidget);
      await tap('Enable microphone');
      expect(calls, isEmpty);
      await _tap(tester, find.byTooltip('Refresh inputs and takes'));
      expect(calls.single, {'op': 'refresh'});
      await _tap(tester, find.byType(DropdownButton<String>));
      await tap('USB microphone');
      expect(calls, hasLength(1));
      await tap('Enable microphone');
      expect(calls.last, {'op': 'enable', 'id': 'usb'});

      final live = {
        'active': true,
        'deviceId': 'usb',
        'level': .45,
        'canRecord': true
      };
      await show(live);
      expect(find.text('Microphone active'), findsOneWidget);
      expect(
          tester
              .widget<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator))
              .value,
          .45);
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isFalse);
      await tap('Live monitoring');
      expect(find.textContaining('loud feedback'), findsOneWidget);
      await tap('Cancel');
      expect(calls, hasLength(2));
      await tap('Live monitoring');
      await tap('Enable monitoring');
      expect(calls.last, {'op': 'settings', 'monitor': true});
      await show({...live, 'monitor': true});
      await tap('Live monitoring');
      expect(calls.last, {'op': 'settings', 'monitor': false});
      await tap('Mute');
      expect(calls.last, {'op': 'settings', 'muted': true});
      await show({...live, 'muted': true});
      expect(find.text('Microphone muted'), findsOneWidget);
      await tap('Unmute');
      expect(calls.last, {'op': 'settings', 'muted': false});
      await show(live);

      for (final setting
          in {'music': 1.0, 'gain': 3.0, 'echo': .6, 'reverb': .6}.entries) {
        final slider = find.byKey(ValueKey('vocal-${setting.key}'));
        final before = calls.length;
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(slider));
        await tester.pumpAndSettle();
        expect(calls, hasLength(before + 1));
        expect(calls.last,
            {'op': 'settings', setting.key: closeTo(setting.value / 2, .02)});
      }
      await tap('Record…');
      await tap('Dry microphone');
      await tap('Record');
      expect(find.text('Record a take'), findsOneWidget);
      await tap('Music and vocals');
      await tap('Dry microphone');
      await _tap(tester, find.byKey(const ValueKey('vocal-compensation')));
      await tap('Record');
      expect(calls.last, {
        'op': 'record',
        'dry': true,
        'mix': true,
        'compensationMs': closeTo(250, 1)
      });
      await show({
        ...live,
        'recording': true,
        'paused': true,
        'frames': 48000 * 61,
        'dropouts': 2
      });
      expect(find.text('Recording paused  00:01:01'), findsOneWidget);
      expect(find.text('Dropouts: 2'), findsOneWidget);
      await tap('Stop recording');
      expect(calls.last, {'op': 'finish'});
      await tap('Disable microphone');
      expect(calls.last, {'op': 'disable'});
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'takes need an idle microphone and explicit destructive confirmation',
      (tester) async {
    final calls = <Map<String, dynamic>>[];
    final takes = [
      {'id': 'first', 'partial': true, 'dry': true},
      {
        'id': 'second',
        'incomplete': true,
        'dropouts': 3,
        'compensationMs': 20,
        'mix': true,
        'dry': true
      },
    ];
    Future<void> show(bool active) => tester.pumpWidget(
            _host({'takes': takes, 'active': active}, (op, args) async {
          calls.add({'op': op, ...args});
        }));
    Future<void> tap(String label) => _tap(tester, find.text(label));
    await show(true);
    expect(find.text('Export dry WAV'), findsNothing);
    expect(find.text('Recover'), findsNothing);
    await show(false);
    expect(find.textContaining('Interrupted'), findsOneWidget);
    expect(find.textContaining('Incomplete'), findsOneWidget);
    expect(find.textContaining('Dropouts: 3'), findsOneWidget);
    expect(find.textContaining('Compensation: 20 ms'), findsOneWidget);
    await tap('Discard…');
    await tap('Cancel');
    expect(calls, isEmpty);
    await tap('Recover');
    await tap('Discard…');
    await tap('Discard take');
    await tap('Export dry WAV');
    await tap('Export mix WAV');
    expect(calls, [
      {'op': 'recover', 'id': 'first'},
      {'op': 'discard', 'id': 'first'},
      {'op': 'export', 'id': 'second', 'kind': 'dry'},
      {'op': 'export', 'id': 'second', 'kind': 'mix'},
    ]);
  });

  testWidgets('a pending request survives scrolling and handles late failure',
      (tester) async {
    final result = Completer<void>();
    var requests = 0;
    await tester.pumpWidget(_host({'devices': _devices}, (op, args) async {
      requests++;
      await result.future;
    }));
    await _tap(tester, find.byType(DropdownButton<String>));
    await _tap(tester, find.text('Headset'));
    await _tap(tester, find.text('Enable microphone'));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 1200));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Enable microphone'));
    expect(requests, 1);
    result.completeError(StateError('Permission denied'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permission denied'), findsOneWidget);
    expect(find.text('Microphone off'), findsOneWidget);
  });

  testWidgets('a disconnected input invalidates an open record dialog',
      (tester) async {
    final commands = <String>[];
    Future<void> show(Map<String, dynamic> state) =>
        tester.pumpWidget(_host(state, (op, args) async {
          commands.add(op);
        }));
    await show({'deviceId': 'usb', 'active': true, 'canRecord': true});
    await _tap(tester, find.text('Record…'));
    await show({
      'error': 'Input disconnected',
      'devices': [_devices.first]
    });
    await _tap(tester, find.text('Record'));
    expect(commands, isEmpty);
    expect(find.text('Input disconnected'), findsOneWidget);
    expect(find.text('Select microphone'), findsOneWidget);
  });

  testWidgets('closing the operator ignores a late command failure',
      (tester) async {
    final request = Completer<void>();
    await tester.pumpWidget(_host({}, (op, args) => request.future));
    await _tap(tester, find.byTooltip('Refresh inputs and takes'));
    expect(find.text('Working…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    request.completeError(StateError('Closed'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
