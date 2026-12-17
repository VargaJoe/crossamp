import 'dart:async';

import 'package:cross_amp/services/android_runtime.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FocusNative extends NativeAudioBackend {
  Playback state = const Playback(
      path: '/owned/tone.wav', status: 'playing', positionMs: 1500);
  int plays = 0;
  Playback status(String value) => state =
      Playback(path: state.path, status: value, positionMs: state.positionMs);
  @override
  Future<Playback> snapshot() async => state;
  @override
  Future<Playback> play() async {
    plays++;
    return status('playing');
  }

  @override
  Future<Playback> pause() async =>
      state.status == 'stopped' ? state : status('paused');
  @override
  Future<Playback> stop() async => status('stopped');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const codec = StandardMethodCodec();
  late _FocusNative native;
  late AndroidAudioBackend backend;
  late List<MethodCall> calls;
  late bool recoveryValid;
  Future<void> incoming(String op) async {
    final done = Completer<void>();
    // Inject a genuine incoming platform message into the registered handler.
    // ignore: deprecated_member_use
    messenger.handlePlatformMessage(
        AndroidRuntime.channel.name,
        codec.encodeMethodCall(MethodCall('mediaCommand', {
          'op': op,
          'args': {'ticket': 7}
        })), (data) {
      try {
        codec.decodeEnvelope(data!);
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    await done.future;
  }

  setUp(() {
    native = _FocusNative();
    backend = AndroidAudioBackend(nativeBackend: native);
    calls = [];
    recoveryValid = true;
    messenger.setMockMethodCallHandler(AndroidRuntime.channel, (call) async {
      calls.add(call);
      if (call.method == 'preparePlayback') {
        final ticket = (call.arguments as Map?)?['focusResumeTicket'];
        if (ticket != null && !recoveryValid) return null;
        return 1;
      }
      if (call.method == 'finishPlayback') return true;
      if (call.method == 'cancelPlayback' &&
          !(call.arguments as Map).containsKey('focusPauseTicket')) {
        recoveryValid = false;
      }
      return null;
    });
  });
  tearDown(() {
    AndroidRuntime.channel.setMethodCallHandler(null);
    messenger.setMockMethodCallHandler(AndroidRuntime.channel, null);
  });
  test('focus pause and resume carry origin only through their own action',
      () async {
    AndroidRuntime.bind((op, args) async {
      if (op == 'pause') {
        expect(args['_focusInterruption'], true);
        await backend.pause();
      } else {
        expect(op, 'play');
        expect(args['_focusResume'], true);
        await backend.play();
      }
    });
    await incoming('focusPause');
    expect((calls.single.arguments as Map)['focusPauseTicket'], 7);
    expect(native.state.status, 'paused');
    await incoming('focusResume');
    expect(calls.firstWhere((c) => c.method == 'preparePlayback').arguments,
        {'focusResumeTicket': 7});
    expect(native.plays, 1);
    expect(native.state.positionMs, 1500);
  });
  test('user Stop rejects a late recovery without native Play or an error',
      () async {
    AndroidRuntime.bind((op, _) async {
      if (op == 'pause') {
        await backend.pause();
      } else {
        await backend.play();
      }
    });
    await incoming('focusPause');
    await backend.stop();
    await incoming('focusResume');
    expect(native.plays, 0);
    expect(native.state.status, 'stopped');
    expect((calls[1].arguments as Map).containsKey('focusPauseTicket'), false);
  });
  test('parallel user transport does not inherit suspended focus-pause origin',
      () async {
    final entered = Completer<void>(), release = Completer<void>();
    AndroidRuntime.bind((op, _) async {
      if (op == 'pause') {
        entered.complete();
        await release.future;
        await backend.pause();
      } else {
        await backend.play();
      }
    });
    final pause = incoming('focusPause');
    await entered.future;
    await backend.stop();
    expect(
        (calls.single.arguments as Map).containsKey('focusPauseTicket'), false);
    release.complete();
    await pause;
    await incoming('focusResume');
    expect(native.plays, 0);
    expect(native.state.status, 'stopped');
  });
  test('later callbacks spawned by recovery have no expired focus authority',
      () async {
    final release = Completer<void>();
    late Future<Playback> later;
    AndroidRuntime.bind((op, _) async {
      if (op == 'pause') {
        await backend.pause();
        later = release.future.then((_) => backend.play());
      }
    });
    await incoming('focusPause');
    release.complete();
    await later;
    expect(calls.firstWhere((c) => c.method == 'preparePlayback').arguments,
        isNull);
    expect(native.plays, 1);
  });
}
