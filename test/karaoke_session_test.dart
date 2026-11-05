import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/services/karaoke/source_timeline.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

class KaraokeBackend extends FakeAudioBackend implements KaraokeAudioBackend {
  Completer<void>? entryGate;
  Completer<void>? pauseGate, volumeGate;
  final entered = Completer<void>();
  bool active = false, failEntry = false;
  TransitionMode saved = TransitionMode.crossfade;
  @override
  Future<Playback> pause() async {
    final gate = pauseGate;
    pauseGate = null;
    await gate?.future;
    return super.pause();
  }

  @override
  Future<Playback> volume(double value) async {
    final gate = volumeGate;
    volumeGate = null;
    await gate?.future;
    return super.volume(value);
  }

  @override
  Future<Playback> karaoke(bool value) async {
    calls.add('karaoke:$value');
    if (value && !entered.isCompleted) entered.complete();
    await entryGate?.future;
    active = value;
    if (failEntry) throw StateError('Entry failed');
    return update(
        status: 'paused', transitionMode: value ? 'original' : saved.wire);
  }

  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) async {
    saved = mode;
    return update(transitionMode: active ? 'original' : mode.wire);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('monotonic midpoint anchors stay bounded for 20 simulated minutes', () {
    var now = 0;
    final timeline = SourceTimeline(monotonicMs: () => now);
    final errors = <double>[];
    for (var sample = 0; sample <= 24000; sample++) {
      final sent = sample * 50;
      final rpc = 2 + sample % 17;
      now = sent + rpc;
      timeline.accept(
          sentMs: sent,
          receivedMs: now,
          generation: 4,
          positionMs: sent + rpc ~/ 2,
          durationMs: 1300000,
          status: 'playing',
          advancing: true,
          nativeUncertaintyMs: 3);
      now += 16;
      errors.add(
          ((timeline.toJson()['positionMs'] as num) - now).abs().toDouble());
    }
    errors.sort();
    expect(errors[(errors.length * .95).floor()], lessThanOrEqualTo(1));
    expect(errors.last, lessThanOrEqualTo(1));
  });

  test('stale and invalid generations stop extrapolation; pause remains frozen',
      () {
    var now = 100;
    final timeline = SourceTimeline(monotonicMs: () => now);
    void sample(String status, bool advancing, int generation) =>
        timeline.accept(
            sentMs: now,
            receivedMs: now,
            generation: generation,
            positionMs: 1000,
            durationMs: 5000,
            status: status,
            advancing: advancing,
            nativeUncertaintyMs: 1);
    sample('playing', true, 1);
    now += 251;
    expect(timeline.toJson()['valid'], false);
    expect(timeline.toJson()['advancing'], false);
    timeline.invalidate();
    expect(timeline.toJson()['valid'], false);
    sample('paused', false, 2);
    now += 60000;
    expect(timeline.toJson()['positionMs'], 1000);
    expect(timeline.toJson()['valid'], true);
    sample('playing', false, 3);
    now += 80;
    expect(timeline.toJson()['positionMs'], 1000);
  });

  late Directory directory;
  late KaraokeBackend backend;
  late PlayerController player;
  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('crossamp-karaoke-session-');
    backend = KaraokeBackend();
    player = PlayerController(
        backend: backend,
        storage: File('${directory.path}/player.json'),
        poll: false);
    await player.initialize();
    player.tracks = [const TrackItem('test.wav', 'Reference')];
    backend.update(path: 'test.wav', status: 'playing', positionMs: 2345);
    await player.pollNow();
    backend.calls.clear();
  });
  tearDown(() async {
    await player.save();
    player.dispose();
    await directory.delete(recursive: true);
  });

  test(
      'entry preserves source position and latest saved preference, restart idle',
      () async {
    await player.startKaraoke('test.wav');
    expect(backend.calls.take(3), ['pause', 'karaoke:true', 'play']);
    expect(player.karaokeActive, true);
    expect(player.playback.positionMs, 2345);
    expect(player.transitionMode, TransitionMode.crossfade);
    await player.setTransition(mode: TransitionMode.beatSync);
    expect(player.playback.transitionMode, 'original');
    await player.exitKaraoke();
    expect(player.playback.status, 'paused');
    expect(player.playback.transitionMode, 'beatSync');
    await player.save();
    final data = jsonDecode(await player.storage.readAsString()) as Map;
    expect(data['transitionMode'], 'beatSync');
    expect(data.containsKey('karaokeActive'), false);
    expect(data.containsKey('playback'), false);
  });

  test('Stop queued during entry cannot trigger a late start', () async {
    backend.entryGate = Completer<void>();
    final start = player.startKaraoke('test.wav');
    await backend.entered.future;
    final stop = player.stop();
    backend.entryGate!.complete();
    await Future.wait([start, stop]);
    expect(backend.calls.contains('play'), false);
    expect(player.playback.status, 'stopped');
    expect(player.sourceTimeline.toJson()['valid'], false);
  });

  test(
      'closing last surface before initial pause settles cancels pending Start',
      () async {
    final session = PlayerSession(
        kind: 'main', window: null, rootId: 'main', owner: player);
    final gate = Completer<void>();
    backend.pauseGate = gate;
    final start = player.startKaraoke('test.wav');
    await Future<void>.delayed(Duration.zero);
    expect(player.karaokeActive, false);
    expect(player.karaokeStarting, true);
    final close = session.command('hide', {'panel': 'karaoke'});
    gate.complete();
    await Future.wait([start, close]);
    expect(backend.calls.contains('play'), false);
    expect(player.karaokeActive, false);
    expect(backend.active, false);
    session.dispose();
  });

  test('overlapping settings preserve playing karaoke', () async {
    await player.startKaraoke('test.wav');
    backend.calls.clear();
    final gate = Completer<void>();
    backend.volumeGate = gate;
    final first = player.setVolume(.4);
    await Future<void>.delayed(Duration.zero);
    final second = player.setVolume(.5);
    gate.complete();
    await Future.wait([first, second]);
    expect(player.playback.status, 'playing');
    expect(backend.calls.contains('pause'), false);
  });

  test('failed entry and invalid recording leave playback paused', () async {
    backend.failEntry = true;
    await player.startKaraoke('test.wav');
    expect(player.error, contains('Entry failed'));
    expect(player.playback.status, 'paused');
    expect(backend.calls.contains('play'), false);
    await player.startKaraoke('missing.wav');
    expect(player.playback.status, 'paused');
  });
}
