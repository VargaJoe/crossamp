import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class FakeAudioBackend implements AudioBackend {
  Playback state = const Playback();
  final calls = <String>[];
  String? failingPath;
  bool failEqualizer = false, failQueue = false, failTransition = false;
  Playback? transitionReply;
  List<String> queued = [];
  bool shuffled = false, repeated = false;
  Playback? queueReply, nextReply, previousReply;
  Completer<void>? loadGate;
  Completer<void>? loadStarted;
  Completer<Playback>? snapshotGate;
  int probeCalls = 0;
  Map<String, TrackMetadataProbe> metadata = {};

  @override
  Future<List<TrackMetadataProbe>> probe(List<String> paths) async {
    probeCalls++;
    return [
      for (final path in paths)
        metadata[path] ??
            TrackMetadataProbe(
                path: path,
                title: 'Metadata: ${p.basename(path)}',
                durationMs: 120000)
    ];
  }

  Playback update({
    String? path,
    String? title,
    String? status,
    int? positionMs,
    int? durationMs,
    double? volume,
    String? transitionMode,
  }) {
    return state = Playback(
      path: path ?? state.path,
      title: title ?? state.title,
      status: status ?? state.status,
      positionMs: positionMs ?? state.positionMs,
      durationMs: durationMs ?? state.durationMs,
      volume: volume ?? state.volume,
      balance: state.balance,
      sampleRate: state.sampleRate,
      channels: state.channels,
      bitrateKbps: state.bitrateKbps,
      transitionMode: transitionMode ?? state.transitionMode,
      transitionPhase: state.transitionPhase,
      transitionProgress: state.transitionProgress,
      transitionOutgoingPath: state.transitionOutgoingPath,
      transitionIncomingPath: state.transitionIncomingPath,
      transitionNotice: state.transitionNotice,
    );
  }

  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) async {
    calls.add('transition:${mode.wire}:$durationMs');
    if (failTransition) throw StateError('Transition unavailable');
    return state = transitionReply ?? update(transitionMode: mode.wire);
  }

  @override
  Future<Playback> load(String path) async {
    calls.add('load:$path');
    loadStarted?.complete();
    await loadGate?.future;
    if (path == failingPath) throw StateError('Unsupported audio payload');
    return update(
      path: path,
      title: 'Metadata: ${p.basename(path)}',
      status: 'stopped',
      positionMs: 0,
      durationMs: 120000,
    );
  }

  @override
  Future<Playback> play() async {
    calls.add('play');
    return update(status: 'playing');
  }

  @override
  Future<Playback> pause() async {
    calls.add('pause');
    return update(status: 'paused');
  }

  @override
  Future<Playback> stop() async {
    calls.add('stop');
    return update(status: 'stopped', positionMs: 0);
  }

  @override
  Future<Playback> seek(int ms) async {
    calls.add('seek:$ms');
    return update(positionMs: ms.clamp(0, state.durationMs));
  }

  @override
  Future<Playback> volume(double value) async {
    calls.add('volume:$value');
    return update(volume: value);
  }

  @override
  Future<Playback> snapshot() async {
    calls.add('snapshot');
    if (snapshotGate != null) return snapshotGate!.future;
    return state;
  }

  @override
  Future<Playback> queue(List<String> paths, bool shuffle, bool repeat) async {
    calls.add('queue');
    if (failQueue) throw StateError('Queue unavailable');
    if (queueReply != null) state = queueReply!;
    if (paths.isEmpty ||
        (queued.contains(state.path) && !paths.contains(state.path))) {
      update(status: 'stopped', positionMs: 0);
    }
    queued = List.of(paths);
    shuffled = shuffle;
    repeated = repeat;
    return state;
  }

  @override
  Future<Playback> next() async {
    calls.add('next');
    return state = nextReply ?? state;
  }

  @override
  Future<Playback> previous() async {
    calls.add('previous');
    return state = previousReply ?? state;
  }

  @override
  Future<Playback> equalizer(
    bool enabled,
    double preamp,
    List<double> bands,
  ) async {
    calls.add('equalizer:$enabled:$preamp:${bands.join(',')}');
    if (failEqualizer) throw StateError('Device EQ unavailable');
    return state;
  }
}

void main() {
  late Directory directory;
  late FakeAudioBackend backend;
  late PlayerController player;
  late List<String> paths;

  Future<String> createFile(String relative) async {
    final file = File(p.join(directory.path, relative));
    await file.parent.create(recursive: true);
    await file.writeAsBytes([0, 1, 2, 3]);
    return p.normalize(file.absolute.path);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crossamp-player-test-');
    backend = FakeAudioBackend();
    player = PlayerController(
      backend: backend,
      storage: File(p.join(directory.path, 'settings', 'player.json')),
      poll: false,
    );
    paths = [
      await createFile('one.mp3'),
      await createFile('two.FLAC'),
      await createFile('three.wav'),
    ];
    await player.initialize();
    backend.calls.clear();
  });

  tearDown(() async {
    await player.save();
    player.dispose();
    await directory.delete(recursive: true);
  });

  test('imports existing supported files once and selects first new track',
      () async {
    final unsupported = await createFile('notes.txt');
    await player.addFiles([
      paths[0],
      p.join(directory.path, '.', 'one.mp3'),
      paths[1],
      unsupported,
      p.join(directory.path, 'missing.mp3'),
    ]);
    expect(player.tracks.map((track) => track.path), paths.take(2));
    expect(player.currentIndex, 0);
    expect(player.tracks.first.title, 'Metadata: one.mp3');
    expect(player.tracks.first.durationMs, 120000);
    expect(player.playback.status, 'playing');
    expect(backend.calls, ['queue', 'load:${paths[0]}', 'play']);

    await player.addFiles([paths[1], paths[2]]);
    expect(player.tracks.map((track) => track.path), paths);
    expect(player.currentIndex, 2);
    expect(player.playback.path, paths[2]);
  });

  test(
      'recursive folder import sorts supported files and preserves playback on append',
      () async {
    final root = p.join(directory.path, 'album');
    final second = await createFile('album/b.ogg');
    final first = await createFile('album/a.FLAC');
    final nested = await createFile('album/disc/c.wav');
    await createFile('album/cover.png');
    await createFile('album/unsupported.aac');
    await player.addFolder(root);
    expect(player.tracks.map((track) => track.path), [first, second, nested]);
    expect(player.playback.path, first);

    backend.calls.clear();
    final extra = await createFile('more/d.mp3');
    await player.addFolder(p.dirname(extra));
    expect(player.tracks.last.path, extra);
    expect(player.playback.path, first);
    expect(backend.calls, ['queue']);
  });

  test('skin, panel and scale changes retain queue, position and playback',
      () async {
    await player.addFiles(paths);
    await player.seek(const Duration(seconds: 37));
    final playback = player.playback;
    final tracks = List<TrackItem>.of(player.tracks);
    backend.calls.clear();

    player.setSkin(p.join(directory.path, 'custom.wsz'));
    player.setPanel('equalizer', true);
    player.setPanel('playlist', false);
    player.setScale(2);
    player.setPlaylistHeight(348);
    player.setSkin(null);
    player.setPanel('equalizer', false);

    expect(player.playback, same(playback));
    expect(player.tracks, tracks);
    expect(player.currentIndex, 0);
    expect(player.playback.positionMs, 37000);
    expect(player.playback.status, 'playing');
    expect(player.eqVisible, isFalse);
    expect(player.playlistVisible, isFalse);
    expect(player.scale, 2);
    expect(backend.calls, isEmpty);
  });

  test('reordering and removing earlier rows preserve current track identity',
      () async {
    await player.addFiles(paths, autoplay: false);
    await player.playIndex(1);
    backend.calls.clear();

    await player.reorder(1, 3);
    expect(player.tracks.map((track) => track.path),
        [paths[0], paths[2], paths[1]]);
    expect(player.currentIndex, 2);
    expect(player.playback.path, paths[1]);
    await player.remove(0);
    expect(player.currentIndex, 1);
    expect(player.tracks[player.currentIndex].path, paths[1]);
    expect(backend.calls, ['queue', 'queue']);

    await player.remove(player.currentIndex);
    expect(player.currentIndex, -1);
    expect(player.playback.status, 'stopped');
    expect(backend.calls, ['queue', 'queue', 'queue']);
    await player.play();
    expect(player.playback.path, paths[2]);
    expect(player.currentIndex, 0);
  });

  test('polling adopts native advancement and never triggers an EOF load',
      () async {
    await player.addFiles(paths.take(2).toList());
    backend.calls.clear();
    backend.update(path: paths[1], title: 'Second', positionMs: 47);
    await player.pollNow();
    expect(player.currentIndex, 1);
    expect(player.playback.positionMs, 47);
    expect(player.tracks[1].title, 'Metadata: two.FLAC');
    expect(player.playback.title, 'Metadata: two.FLAC');
    expect(backend.calls, ['snapshot']);
    backend.calls.clear();
    backend.update(status: 'ended', positionMs: 120000);
    await player.pollNow();
    await player.pollNow();
    expect(player.currentIndex, 1);
    expect(player.playback.status, 'ended');
    expect(backend.calls, ['snapshot', 'snapshot']);
  });

  test('idle restored selection follows its row through queue edits', () async {
    await player.addFiles(paths, autoplay: false);
    player.currentIndex = 1;
    await player.reorder(1, 3);
    expect(player.currentIndex, 2);
    await player.remove(0);
    expect(player.currentIndex, 1);
    expect(player.tracks[player.currentIndex].path, paths[1]);
    expect(player.playback.path, isEmpty);
  });

  test('modes and manual navigation delegate to the authoritative native queue',
      () async {
    await player.addFiles(paths);
    await player.toggleRepeat();
    await player.toggleShuffle();
    expect(backend.repeated, isTrue);
    expect(backend.shuffled, isTrue);
    backend.calls.clear();
    backend.nextReply =
        Playback(path: paths[2], status: 'playing', positionMs: 3);
    await player.next();
    expect(player.currentIndex, 2);
    backend.previousReply = Playback(path: paths[1], status: 'playing');
    await player.previous();
    expect(player.currentIndex, 1);
    expect(backend.calls, ['next', 'previous']);
  });

  test('queue edit reconciles a transition that beat the UI poll', () async {
    await player.addFiles(paths);
    backend.queueReply =
        Playback(path: paths[1], status: 'playing', positionMs: 19);
    await player.reorder(2, 0);
    expect(player.currentIndex, 2);
    expect(player.playback.positionMs, 19);
    // Removing the now-audible track is handled atomically by Rust.
    await player.remove(2);
    expect(player.currentIndex, -1);
    expect(player.playback.status, 'stopped');
    expect(backend.queued, [paths[2], paths[0]]);
  });

  test('failed queue edits and mode updates preserve committed UI state',
      () async {
    await player.addFiles(paths);
    backend.failQueue = true;
    await player.remove(1);
    expect(player.tracks.map((track) => track.path), paths);
    await player.toggleShuffle();
    expect(player.shuffle, isFalse);
    expect(player.error, contains('Queue unavailable'));
  });

  test('native preparation failure adopts terminal state and exposes error',
      () async {
    await player.addFiles(paths);
    backend.state = Playback(
        path: paths[0],
        status: 'ended',
        positionMs: 120000,
        error: 'Cannot prepare next track');
    await player.pollNow();
    expect(player.playback.status, 'ended');
    expect(player.currentIndex, 0);
    expect(player.error, contains('Cannot prepare next track'));
  });

  test('late snapshot cannot overwrite a completed manual track change',
      () async {
    await player.addFiles(paths);
    final stale = backend.state;
    backend.snapshotGate = Completer<Playback>();
    final polling = player.pollNow();
    await player.playIndex(2);
    backend.snapshotGate!.complete(stale);
    await polling;
    expect(player.currentIndex, 2);
    expect(player.playback.path, paths[2]);
  });

  test('serialized commands wait for load and polling cannot overwrite them',
      () async {
    await player.addFiles(paths, autoplay: false);
    backend.calls.clear();
    backend.loadGate = Completer<void>();
    backend.loadStarted = Completer<void>();

    final start = player.playIndex(1);
    await backend.loadStarted!.future;
    final pause = player.pause();
    final seek = player.seek(const Duration(seconds: 15));
    await player.pollNow();
    expect(backend.calls, ['load:${paths[1]}']);

    backend.loadGate!.complete();
    await Future.wait([start, pause, seek]);
    expect(backend.calls, ['load:${paths[1]}', 'play', 'pause', 'seek:15000']);
    expect(player.playback.status, 'paused');
    expect(player.playback.positionMs, 15000);
  });

  test('persists queue and preferences, restores without autoplay or position',
      () async {
    await player.addFiles(paths);
    await player.playIndex(1);
    await player.seek(const Duration(seconds: 25));
    await player.setVolume(0.42);
    await player.setEqualizer(enabled: true, preampDb: 3, band: 4, gain: -5);
    player.setSkin(p.join(directory.path, 'skin.wsz'));
    player.setPanel('equalizer', true);
    player.setPanel('playlist', false);
    player.setScale(2);
    player.setPlaylistHeight(348);
    await player.toggleRepeat();
    await player.toggleShuffle();
    await player.save();

    final saved = jsonDecode(await player.storage.readAsString()) as Map;
    expect(saved.containsKey('playback'), isFalse);
    expect(saved.containsKey('error'), isFalse);
    final restoredBackend = FakeAudioBackend();
    final restored = PlayerController(
      backend: restoredBackend,
      storage: player.storage,
      poll: false,
    );
    try {
      await restored.initialize();
      expect(restored.tracks.map((track) => track.path), paths);
      expect(restored.currentIndex, 1);
      expect(restored.skinPath, player.skinPath);
      expect(restored.eqVisible, isTrue);
      expect(restored.playlistVisible, isFalse);
      expect(restored.scale, 2);
      expect(restored.playlistHeight, 348);
      expect(restored.repeat, isTrue);
      expect(restored.shuffle, isTrue);
      expect(restored.eqEnabled, isTrue);
      expect(restored.preamp, 3);
      expect(restored.bands[4], -5);
      expect(restored.playback.volume, 0.42);
      expect(restored.playback.status, 'stopped');
      expect(restored.playback.positionMs, 0);
      expect(restoredBackend.calls.any((call) => call.startsWith('load:')),
          isFalse);
      expect(restoredBackend.calls, isNot(contains('play')));

      await restored.play();
      expect(restored.playback.path, paths[1]);
    } finally {
      restored.dispose();
    }
  });

  test(
      'load failures preserve current playback and subsequent commands recover',
      () async {
    await player.addFiles(paths);
    final previous = player.playback;
    backend.failingPath = paths[1];

    await player.playIndex(1);
    expect(player.error, contains('Unsupported audio payload'));
    expect(player.currentIndex, 0);
    expect(player.playback, same(previous));

    await player.pause();
    expect(player.error, isNull);
    expect(player.playback.status, 'paused');
    backend.failEqualizer = true;
    await player.setEqualizer(enabled: true, band: 3, gain: 10);
    expect(player.error, contains('Device EQ unavailable'));
    expect(player.eqEnabled, isFalse);
    expect(player.bands[3], 0);
  });

  test('empty imports and missing folders expose useful errors without loading',
      () async {
    await player.addFiles([p.join(directory.path, 'missing.wav')]);
    expect(player.error, contains('No new supported audio files'));
    expect(player.tracks, isEmpty);
    await player.addFolder(p.join(directory.path, 'missing-folder'));
    expect(player.error, contains('Could not scan folder'));
    expect(backend.calls, isEmpty);
  });

  test('seek, volume and EQ clamp values before sending to backend', () async {
    await player.addFiles(paths);
    await player.seek(const Duration(seconds: -2));
    expect(player.playback.positionMs, 0);
    await player.seek(const Duration(hours: 1));
    expect(player.playback.positionMs, 120000);
    await player.setVolume(2);
    expect(player.playback.volume, 1);
    await player.setVolume(-1);
    expect(player.playback.volume, 0);
    await player.setEqualizer(enabled: true, preampDb: 99, band: 0, gain: -99);
    expect(player.preamp, 12);
    expect(player.bands.first, -12);
    await player.setEqualizer(reset: true);
    expect(player.preamp, 0);
    expect(player.bands, List<double>.filled(10, 0));
  });

  test('file import probes metadata once and persists it compatibly', () async {
    backend.metadata[paths[0]] = TrackMetadataProbe(
        path: paths[0],
        title: 'Song title',
        artist: 'Artist',
        album: 'Album',
        durationMs: 123456);

    await player.addFiles(paths.take(2).toList(), autoplay: false);
    expect(backend.probeCalls, 1);
    expect(player.tracks[0].title, 'Song title');
    expect(player.tracks[0].displayTitle, 'Artist – Song title');
    expect(player.tracks[0].album, 'Album');
    expect(player.tracks[0].durationMs, 123456);
    expect(player.tracks[1].title, 'Metadata: two.FLAC');

    await player.save();
    final restored = PlayerController(
        backend: FakeAudioBackend(), storage: player.storage, poll: false);
    try {
      await restored.initialize();
      expect(restored.tracks[0].displayTitle, 'Artist – Song title');
      expect(restored.tracks[0].album, 'Album');
      expect(restored.tracks[0].durationMs, 123456);
    } finally {
      restored.dispose();
    }
  });

  test('legacy persisted rows are metadata-migrated without autoplay',
      () async {
    await player.storage.parent.create(recursive: true);
    await player.storage.writeAsString(jsonEncode({
      'tracks': [
        {'path': paths[0], 'title': 'one.mp3'}
      ],
      'currentIndex': 0,
    }));
    final migrationBackend = FakeAudioBackend()
      ..metadata[paths[0]] = TrackMetadataProbe(
          path: paths[0],
          title: 'Migrated title',
          artist: 'Migrated artist',
          durationMs: 65432);
    final migrated = PlayerController(
        backend: migrationBackend, storage: player.storage, poll: false);
    try {
      await migrated.initialize();
      expect(migrationBackend.probeCalls, 1);
      expect(migrated.tracks.single.displayTitle,
          'Migrated artist – Migrated title');
      expect(migrated.tracks.single.durationMs, 65432);
      expect(migrated.tracks.single.metadataProbed, isTrue);
      expect(migrationBackend.calls, isNot(contains('play')));
      expect(migrationBackend.calls.any((call) => call.startsWith('load:')),
          isFalse);
      await migrated.save();
      final saved = jsonDecode(await player.storage.readAsString()) as Map;
      expect((saved['tracks'] as List).single['metadataProbed'], isTrue);
    } finally {
      migrated.dispose();
    }
  });

  test('named EQ presets save, apply, overwrite, delete and persist', () async {
    await player.setEqualizer(enabled: true, preampDb: 3, band: 4, gain: -5);
    await player.saveEqualizerPreset('Night');
    expect(player.activeEqPreset, 'Night');
    expect(player.eqPresets.single.toJson(), {
      'name': 'Night',
      'enabled': true,
      'preamp': 3.0,
      'bands': [0.0, 0.0, 0.0, 0.0, -5.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    });

    await player.setEqualizer(enabled: false, preampDb: -2, band: 4, gain: 1);
    expect(player.activeEqPreset, isNull);
    backend.calls.clear();
    await player.applyEqualizerPreset('night');
    expect(player.eqEnabled, isTrue);
    expect(player.preamp, 3);
    expect(player.bands[4], -5);
    expect(player.activeEqPreset, 'Night');
    expect(backend.calls.single, startsWith('equalizer:true:3.0:'));

    await player.setEqualizer(preampDb: 6);
    await player.saveEqualizerPreset('NIGHT');
    expect(player.error, contains('already exists'));
    expect(player.eqPresets.single.preamp, 3);
    await player.saveEqualizerPreset('NIGHT', overwrite: true);
    expect(player.error, isNull);
    expect(player.eqPresets.single.name, 'NIGHT');
    expect(player.eqPresets.single.preamp, 6);
    await player.save();

    final restoredBackend = FakeAudioBackend();
    final restored = PlayerController(
        backend: restoredBackend, storage: player.storage, poll: false);
    try {
      await restored.initialize();
      expect(restored.eqPresets.single.name, 'NIGHT');
      expect(restored.activeEqPreset, 'NIGHT');
      expect(restoredBackend.calls, isNot(contains('play')));
      await restored.deleteEqualizerPreset('night');
      expect(restored.eqPresets, isEmpty);
      expect(restored.activeEqPreset, isNull);
      expect(restored.preamp, 6,
          reason: 'deleting a preset must not alter the live EQ');
    } finally {
      restored.dispose();
    }
  });

  test('Flat is built in and invalid preset records are ignored safely',
      () async {
    await player.storage.parent.create(recursive: true);
    await player.storage.writeAsString(jsonEncode({
      'eqEnabled': true,
      'preamp': 2,
      'bands': [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
      'eqPresets': [
        null,
        {'name': 'Missing fields'},
        {
          'name': 'Too few bands',
          'enabled': true,
          'preamp': 0,
          'bands': [0]
        },
        {
          'name': 'Valid',
          'enabled': true,
          'preamp': 99,
          'bands': [-99, 0, 0, 0, 0, 0, 0, 0, 0, 99]
        },
      ],
      'activeEqPreset': 'Missing fields',
    }));
    await player.initialize();
    expect(player.error, isNull);
    expect(player.eqEnabled, isTrue);
    expect(player.preamp, 2);
    expect(player.bands.first, 1);
    expect(player.eqPresets.single.name, 'Valid');
    expect(player.eqPresets.single.preamp, 12);
    expect(player.eqPresets.single.bands.first, -12);
    expect(player.activeEqPreset, isNull);

    await player.applyEqualizerPreset(EqualizerPreset.flatName);
    expect(player.eqEnabled, isFalse);
    expect(player.preamp, 0);
    expect(player.bands, List<double>.filled(10, 0));
    expect(player.activeEqPreset, EqualizerPreset.flatName);
    await player.saveEqualizerPreset('Flat');
    expect(player.error, contains('reserved'));
    expect(player.eqPresets.single.name, 'Valid');
  });

  test(
      'missing preferences apply crossfade before queue setup without autoplay',
      () async {
    await player.initialize();
    expect(player.transitionMode, TransitionMode.crossfade);
    expect(player.transitionDurationMs, 5000);
    expect(backend.calls.first, 'transition:crossfade:5000');
    expect(backend.calls.last, 'queue');
    expect(backend.calls, isNot(contains('play')));
  });

  test('transition choices persist and restore before loading sources',
      () async {
    for (final mode in TransitionMode.values) {
      await player.setTransition(mode: mode, durationMs: 8000);
      await player.save();
      final restoredBackend = FakeAudioBackend();
      final restored = PlayerController(
          backend: restoredBackend, storage: player.storage, poll: false);
      try {
        await restored.initialize();
        expect(restored.transitionMode, mode);
        expect(restored.transitionDurationMs, 8000);
        expect(restoredBackend.calls.first, 'transition:${mode.wire}:8000');
        expect(restoredBackend.calls.any((call) => call.startsWith('load:')),
            isFalse);
      } finally {
        restored.dispose();
      }
    }
  });

  test('unknown and malformed transition preferences safely use defaults',
      () async {
    for (final invalid in [
      {'transitionMode': 'futureMode', 'transitionDurationMs': 999999},
      {'transitionMode': 7, 'transitionDurationMs': '5000'},
      {'transitionMode': {}, 'transitionDurationMs': 1000.5},
    ]) {
      await player.storage.parent.create(recursive: true);
      await player.storage.writeAsString(jsonEncode(invalid));
      await player.initialize();
      expect(player.transitionMode, TransitionMode.crossfade);
      expect(player.transitionDurationMs, 5000);
      expect(player.error, isNull);
    }
    await player.storage.writeAsString('{broken');
    await player.initialize();
    expect(player.transitionMode, TransitionMode.crossfade);
    expect(backend.calls.last, 'queue');
    expect(player.error, contains('Could not restore player'));
  });

  test(
      'failed transition settings preserve committed preference and source state',
      () async {
    await player.setTransition(
        mode: TransitionMode.crossfade, durationMs: 3000);
    await player.addFiles(paths);
    final previous = player.playback;
    backend.failTransition = true;
    await player.setTransition(
        mode: TransitionMode.beatSync, durationMs: 10000);
    expect(player.transitionMode, TransitionMode.crossfade);
    expect(player.transitionDurationMs, 3000);
    expect(player.playback, same(previous));
    expect(player.error, contains('Transition unavailable'));
    await player.save();
    final saved = jsonDecode(await player.storage.readAsString()) as Map;
    expect(saved['transitionMode'], 'crossfade');
    expect(saved['transitionDurationMs'], 3000);
    backend.calls.clear();
    await player.setTransition(durationMs: 4000);
    expect(backend.calls, isEmpty);
    expect(player.transitionDurationMs, 3000);
  });

  test('late poll cannot replace transition command telemetry', () async {
    await player.addFiles(paths);
    final stale = backend.state;
    backend.snapshotGate = Completer<Playback>();
    final polling = player.pollNow();
    backend.transitionReply = Playback(
        path: paths[1],
        title: 'Incoming',
        positionMs: 4200,
        transitionMode: 'beatSync',
        transitionPhase: 'overlapping',
        transitionProgress: 0.6,
        transitionOutgoingPath: paths[0],
        transitionIncomingPath: paths[1],
        transitionNotice: 'Beat timing uncertain; using crossfade.');
    await player.setTransition(mode: TransitionMode.beatSync);
    backend.snapshotGate!.complete(stale);
    await polling;
    expect(player.currentIndex, 1);
    expect(player.playback.positionMs, 4200);
    final broadcast = Playback.fromJson(player.playback.toJson());
    expect(broadcast.transitionPhase, 'overlapping');
    expect(broadcast.transitionProgress, 0.6);
    expect(broadcast.transitionOutgoingPath, paths[0]);
    expect(broadcast.transitionIncomingPath, paths[1]);
    expect(broadcast.transitionNotice, contains('using crossfade'));
  });

  test('failed transition restore retains settings without publishing sources',
      () async {
    backend.failTransition = true;
    await player.initialize();
    expect(player.transitionMode, TransitionMode.crossfade);
    expect(backend.calls, ['transition:crossfade:5000']);
    expect(player.error, contains('Transition unavailable'));
  });

  test('clear stops playback and discards the current queue', () async {
    await player.addFiles(paths);
    await player.clear();
    expect(player.tracks, isEmpty);
    expect(player.currentIndex, -1);
    expect(player.playback.status, 'stopped');
    backend.calls.clear();
    await player.play();
    expect(backend.calls, isEmpty);
  });
}
