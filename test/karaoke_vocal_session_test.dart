// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'package:cross_amp/services/karaoke/vocal_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Port extends VocalPort {
  _Port() : super('test');
  final calls = <String>[];
  int token = 0;
  bool active = false, recording = false, denied = false;
  Completer<void>? opening, permission, polling;
  @override
  Future<List<VocalMap>> devices() async => [
        {'id': 'usb', 'name': 'USB'}
      ];
  @override
  Future<List<VocalMap>> takes(String action, String id) async {
    calls.add('takes:$action');
    return [
      {'id': 'saved', 'dry': true, 'mix': false, 'partial': false},
      {'id': 'partial', 'mix': true, 'partial': true}
    ];
  }

  @override
  Future<void> startInput(String id, int token) async {
    calls.add('start:$id');
    if (denied) throw PlatformException(code: 'mic_permission');
    await permission?.future;
  }

  @override
  Future<void> stopInput() async {
    calls.add('micStop');
  }

  @override
  Future<VocalMap> control(String action, String input, int epoch,
      VocalMap settings, VocalMap values) async {
    calls.add(action);
    if (action == 'status') await polling?.future;
    if (action == 'enable') {
      await opening?.future;
      token = epoch;
      active = true;
    }
    if (action == 'record') recording = true;
    if (action == 'finish' || action == 'disable') recording = false;
    if (action == 'disable') active = false;
    return {'active': active, 'recording': recording, 'level': 0.5};
  }

  @override
  Future<bool> export(String id, String kind) async {
    calls.add('save:$id:$kind');
    return true;
  }
}

void main() {
  late _Port port;
  late VocalSession session;
  late bool allowed;
  VocalMap state() => session.snapshot('playing', true);
  Future<void> enable() => session.run('enable', {'id': 'usb'});
  setUp(() async {
    allowed = true;
    port = _Port();
    session = VocalSession(port, () => allowed, () {});
    await session.run('refresh');
  });
  tearDown(() async {
    await session.stop();
  });
  test('enumeration is passive and denial never selects a fallback', () async {
    expect(port.calls, ['takes:list']);
    await session.run('enable', {'id': 'other'});
    expect(port.calls, ['takes:list']);
    port.denied = true;
    await enable();
    expect(state()['error'], contains('denied'));
    expect(state()['error'], contains('Android settings'));
    expect(state()['error'], isNot(contains('PlatformException')));
    expect(port.active, isFalse);
    expect(port.calls,
        containsAllInOrder(['enable', 'start:usb', 'micStop', 'disable']));
  });
  test('closing while native enable is queued releases it in order', () async {
    port.opening = Completer();
    final pending = enable();
    final close = session.stop();
    await Future<void>.delayed(Duration.zero);
    expect(port.calls, isNot(contains('disable')));
    port.opening!.complete();
    await Future.wait([pending, close]);
    expect(port.calls, isNot(contains('start:usb')));
    expect(port.active, isFalse);
  });
  test('a late permission response cannot reopen the mic', () async {
    port.permission = Completer();
    final pending = enable();
    await Future<void>.delayed(Duration.zero);
    expect(port.calls.last, 'start:usb');
    allowed = false;
    await session.stop();
    port.permission!.complete();
    await pending;
    expect(session.active, isFalse);
    expect(port.active, isFalse);
    await enable();
    expect(port.active, isFalse);
  });
  test(
      'current interruption ends capture, old interruption cannot stop a later input',
      () async {
    await enable();
    final old = port.token;
    await session.run('settings', {'monitor': true});
    await session.run('record', {'dry': true});
    expect(state()['recording'], true);
    expect(session.snapshot('paused', true)['paused'], true);
    await session.interrupt(old, 'focus');
    expect(port.recording, false);
    expect(state()['error'], contains('focus'));
    await enable();
    await session.interrupt(old, 'route');
    expect(session.active, true);
    expect(state()['monitor'], false);
    expect(state()['echo'], 0);
    expect(state()['reverb'], 0);
  });
  testWidgets('a meter poll cannot swallow the stop-recording button',
      (tester) async {
    await enable();
    await session.run('record', {'dry': true});
    port.polling = Completer();
    await tester.pump(const Duration(milliseconds: 100));
    expect(port.calls.last, 'status');
    final finish = session.run('finish');
    port.polling!.complete();
    await finish;
    expect(port.recording, false);
    await session.stop();
  });
  test('native stop cancels input and refreshes the take list', () async {
    await enable();
    await session.run('record', {'mix': true});
    port.active = false;
    port.recording = false;
    await session.run('status');
    expect(port.calls,
        containsAllInOrder(['status', 'micStop', 'disable', 'takes:list']));
    expect(session.active, false);
  });
  test('only a finalized available stem can leave local storage with mic off',
      () async {
    await enable();
    await session.run('export', {'id': 'saved', 'kind': 'dry'});
    await session.stop();
    await session.run('export', {'id': 'partial', 'kind': 'mix'});
    await session.run('export', {'id': 'saved', 'kind': 'mix'});
    await session.run('discard', {'id': 'saved'});
    expect(port.calls, isNot(contains('takes:discard')));
    await session.run('recover', {'id': 'partial'});
    expect(port.calls, contains('takes:recover'));
    await session.run('export', {'id': 'saved', 'kind': 'dry'});
    expect(port.calls.where((v) => v.startsWith('save:')), ['save:saved:dry']);
  });
}
