import 'dart:async';
import 'dart:io';

import 'package:cross_amp/services/collection_history.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/media_library_access.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:cross_amp/services/visualization_library.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('collection listening recorder', () {
    late List<CollectionListeningRecord> records;
    late CollectionHistoryRecorder recorder;
    late int tick;
    late DateTime wall;

    void observe({
      String? id = 'track-a',
      String? occurrence = 'queue-a',
      String status = 'playing',
      int position = 0,
      int duration = 100000,
      int after = 0,
      bool error = false,
      String? departure,
      bool seek = false,
      bool restart = false,
    }) {
      tick += after;
      wall = wall.add(Duration(milliseconds: after));
      recorder.observe(
          CollectionPlaybackObservation(
              trackId: id,
              occurrenceId: occurrence,
              status: status,
              positionMs: position,
              durationMs: duration,
              hasError: error),
          departure: departure,
          seek: seek,
          restart: restart);
    }

    setUp(() {
      records = [];
      tick = 0;
      wall = DateTime.utc(2026, 10, 28, 12);
      recorder = CollectionHistoryRecorder(
          onRecord: records.add, clock: () => wall, monotonicMs: () => tick);
    });

    test('only confirmed playing with explicit collection identity starts', () {
      observe(status: 'stopped');
      observe(status: 'paused');
      observe(id: null);
      observe(error: true);
      expect(records, isEmpty);
      observe();
      observe(position: 1000, after: 1000);
      observe(position: 100000, status: 'ended', after: 1000);
      observe(position: 100000, status: 'ended', after: 1000);
      expect(records.map((r) => r.outcome), ['started', 'completed']);
      expect(records.last.listenedMs, 2000);
    });

    test('pause, resume, and seek wait exclude inaudible time', () {
      observe();
      observe(position: 1000, after: 1000);
      observe(position: 1200, status: 'paused', after: 200);
      observe(position: 1200, status: 'paused', after: 4800);
      observe(position: 1200);
      observe(position: 2200, after: 1000);
      recorder.suspendAccounting();
      observe(position: 90000, after: 2000, seek: true);
      observe(position: 91000, after: 1000);
      observe(status: 'stopped', after: 1000);
      expect(records.map((r) => r.outcome), ['started', 'stopped']);
      expect(records.last.listenedMs, 4200);
    });

    test('seeking to the end does not turn a short listen into completion', () {
      observe();
      observe(position: 1000, after: 1000);
      recorder.suspendAccounting();
      observe(position: 100000, status: 'ended', seek: true, after: 500);
      expect(records.last.outcome, 'changed');
      expect(records.last.listenedMs, 1000);
    });

    test('duplicate queue entries finish and start separately on auto advance',
        () {
      observe();
      observe(position: 500, after: 500);
      observe(occurrence: 'queue-b', position: 100, after: 500);
      expect(
          records.map((r) => r.outcome), ['started', 'completed', 'started']);
      expect(records[1].trackId, records[2].trackId);
      expect(records[1].occurrenceId, 'queue-a');
      expect(records[2].occurrenceId, 'queue-b');
      expect(records[1].listenedMs, 1000);
    });

    test('manual same-entry restart records skip, with a new listening run',
        () {
      observe();
      observe(position: 5000, after: 5000);
      observe(departure: 'skipped', restart: true);
      expect(records.map((r) => r.outcome), ['started', 'skipped', 'started']);
      expect(records.last.startedAt, isNot(records.first.startedAt));
      expect(records[1].listenedMs, 5000);
    });

    test('same queue occurrence repeating at end creates another play', () {
      observe(duration: 10000);
      observe(position: 9000, duration: 10000, after: 9000);
      observe(position: 1000, duration: 10000, after: 2000);
      expect(
          records.map((r) => r.outcome), ['started', 'completed', 'started']);
      expect(records[1].listenedMs, 10000);
    });

    test('queue mutation is changed; errors cannot become completed', () {
      observe();
      observe(
          id: 'track-b',
          occurrence: 'queue-b',
          after: 500,
          departure: 'changed');
      observe(
          id: 'track-b',
          occurrence: 'queue-b',
          status: 'ended',
          position: 100000,
          after: 500,
          error: true);
      expect(records.map((r) => r.outcome),
          ['started', 'changed', 'started', 'error']);
    });

    test('frozen positions and large forward jumps cannot add playback time',
        () {
      observe();
      observe(after: 60000);
      observe(position: 90000, after: 1000);
      observe(status: 'stopped');
      expect(records.last.listenedMs, 1000);
    });

    test('wall clock rollback cannot create negative times or durations', () {
      observe();
      wall = wall.subtract(const Duration(hours: 2));
      observe(position: 500, after: 500);
      observe(status: 'stopped', departure: 'closed');
      expect(records.last.outcome, 'closed');
      expect(records.last.endedAt.isBefore(records.last.startedAt), isFalse);
      expect(records.last.listenedMs, 500);
    });
  });

  group('player collection history integration', () {
    late Directory temporary;
    late _HistoryBackend backend;
    late PlayerController player;
    late List<CollectionListeningRecord> records;
    late int tick;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('crossamp-history-');
      backend = _HistoryBackend();
      tick = 0;
      records = [];
      player = PlayerController(
          backend: backend,
          storage: File('${temporary.path}/player.json'),
          poll: false,
          historyClock: () =>
              DateTime.utc(2026, 10, 28).add(Duration(milliseconds: tick)),
          historyMonotonicMs: () => tick);
      player.onListeningRecord = (record) async => records.add(record);
      await player.initialize();
    });

    tearDown(() async {
      await player.save();
      player.dispose();
      await temporary.delete(recursive: true);
    });

    const track = TrackItem('/original/song.mp3', 'Song', 100000, 'Artist',
        'Album', true, 'library-track');

    test('library ID survives occurrence, JSON, adoption, metadata and restore',
        () async {
      final decoded = TrackItem.fromJson(TrackItem.occurrence(
              const TrackItem('/original/song.mp3', 'Song', 100000, 'Artist',
                  'Album', false, 'library-track'),
              'old-occurrence')
          .toJson());
      expect(decoded.libraryId, 'library-track');
      await player.importTracks([decoded], mode: SourceAddMode.appendKeepState);
      expect(records, isEmpty);
      expect(player.tracks.single.libraryId, 'library-track');
      await player.playIndex(0);
      expect(player.tracks.single.libraryId, 'library-track');
      expect(records.single.trackId, 'library-track');
      final occurrence = player.tracks.single.queueId;
      await player.save();
      final restored = PlayerController(
          backend: _HistoryBackend(), storage: player.storage, poll: false);
      try {
        await restored.initialize();
        expect(restored.tracks.single.libraryId, 'library-track');
        expect(restored.tracks.single.queueId, occurrence);
        expect(restored.tracks.single.metadataProbed, isTrue);
      } finally {
        restored.dispose();
      }
    });

    test(
        'actual pause, seek, auto transition and close produce truthful records',
        () async {
      await player
          .importTracks([track, track], mode: SourceAddMode.appendAndPlay);
      tick = 1000;
      backend.update(position: 1000);
      await player.pause();
      tick = 10000;
      await player.play();
      tick = 11000;
      backend.update(position: 2000);
      await player.seek(const Duration(milliseconds: 90000));
      tick = 12000;
      backend.update(path: backend.paths[1], position: 0, status: 'playing');
      await player.pollNow();
      expect(
          records.map((r) => r.outcome), ['started', 'completed', 'started']);
      expect(records[1].listenedMs, 3000);
      expect(records[1].occurrenceId, isNot(records[2].occurrenceId));
      tick = 13000;
      await player.stop(closing: true);
      expect(records.last.outcome, 'closed');
      expect(records.last.listenedMs, 1000);
    });

    test('manual next, previous and playIndex are skips, metadata is not play',
        () async {
      await player
          .importTracks([track, track], mode: SourceAddMode.appendAndPlay);
      tick = 1000;
      backend.update(position: 1000);
      await player.next();
      tick = 2000;
      backend.update(position: 1000);
      await player.previous();
      await player.playIndex(0);
      expect(records.where((r) => r.outcome == 'skipped'), hasLength(3));
      expect(records.where((r) => r.outcome == 'started'), hasLength(4));
      final count = records.length;
      await player.setVolume(.5);
      await player.toggleShuffle();
      await player.reorder(0, 2);
      await player.pollNow();
      expect(records, hasLength(count));
    });

    test('seek to end, then Play restarts; queue-only operations do not start',
        () async {
      await player.importTracks([track], mode: SourceAddMode.appendKeepState);
      await player.toggleRepeat();
      expect(records, isEmpty);
      await player.play();
      tick = 1000;
      backend.update(position: 1000);
      await player.seek(const Duration(milliseconds: 100000));
      expect(records.last.outcome, 'changed');
      expect(records.last.listenedMs, 1000);
      await player.play();
      expect(records.where((r) => r.outcome == 'started'), hasLength(2));
    });

    test('PlayIndex restarts the same paused entry even if load returns paused',
        () async {
      await player.importTracks([track], mode: SourceAddMode.appendAndPlay);
      tick = 1000;
      backend.update(position: 1000);
      await player.pause();
      backend.loadStatus = 'paused';
      await player.playIndex(0);
      expect(records.map((r) => r.outcome), ['started', 'skipped', 'started']);
      expect(records[1].listenedMs, 1000);
      expect(records.first.occurrenceId, records.last.occurrenceId);
    });

    test('history startup delays command completion and failed records retry',
        () async {
      final gate = Completer<void>();
      final received = Completer<void>();
      player.onListeningRecord = (record) async {
        if (!received.isCompleted) received.complete();
        await gate.future;
        records.add(record);
      };
      var completed = false;
      final importing = player.importTracks([track],
          mode: SourceAddMode.appendAndPlay).then((_) => completed = true);
      await received.future;
      expect(completed, isFalse);
      gate.complete();
      await importing;
      expect(records.single.outcome, 'started');

      player.onListeningRecord =
          (_) async => throw StateError('disk unavailable');
      await player.stop();
      expect(backend.state.status, 'stopped');
      expect(player.error, contains('disk unavailable'));
      await player.setVolume(0);
      expect(backend.volumeValue, 0,
          reason: 'A collection write failure must not prevent muting.');
      player.onListeningRecord = (record) async => records.add(record);
      await player.flushListeningHistory();
      expect(records.map((r) => r.outcome), ['started', 'stopped']);
      await player.flushListeningHistory();
      expect(records, hasLength(2));
    });

    test('failed history drain still flushes other stores and closes visuals',
        () async {
      final calls = <String>[];
      final session = PlayerSession(
          kind: 'main', window: null, rootId: 'main', owner: player)
        ..mediaLibrary = _FlushLibrary(temporary, calls)
        ..radioLibrary = _FlushRadio(temporary, calls)
        ..visualizations = _ClosingVisualization(temporary, calls);
      try {
        player.onListeningRecord =
            (_) async => throw StateError('history persistence unavailable');
        await player.importTracks([track], mode: SourceAddMode.appendAndPlay);
        final trace = <String>[];
        await session.closeAll(trace: trace.add);
        expect(backend.state.status, 'stopped');
        expect(calls, ['radio.flush', 'library.flush', 'visualizations.close']);
        expect(
            trace.any(
                (entry) => entry.startsWith('saveOrCloseFailed: history:')),
            isTrue);
        expect(trace.last, 'nativeReturned');
      } finally {
        session.dispose();
      }
    });

    test('history failure never gates transport, queue changes or snapshots',
        () async {
      player.onListeningRecord =
          (_) async => throw StateError('history store unavailable');
      await player
          .importTracks([track, track], mode: SourceAddMode.appendAndPlay);
      expect(player.playback.status, 'playing');
      expect(player.pendingListeningRecordCount, 1);

      tick = 1000;
      backend.update(position: 1000);
      await player.next();
      expect(player.currentIndex, 1);
      expect(player.playback.path, backend.paths[1]);
      await player.previous();
      expect(player.currentIndex, 0);
      await player.next();
      expect(player.currentIndex, 1);

      tick = 2000;
      backend.update(position: 1000);
      await player.seek(const Duration(milliseconds: 50000));
      expect(player.playback.positionMs, 50000);

      tick = 3000;
      backend.update(path: backend.paths[0], status: 'playing', position: 0);
      await player.pollNow();
      expect(player.currentIndex, 0,
          reason:
              'Failed persistence must not prevent actual snapshot adoption.');
      expect(player.error, contains('history store unavailable'));
      tick = 4000;
      backend.update(position: 1000);
      await player.pause();
      expect(player.playback.status, 'paused');
      tick = 10000;
      await player.play();
      expect(player.playback.status, 'playing');
      await player.importTracks([track], mode: SourceAddMode.appendKeepState);
      expect(player.tracks, hasLength(3));
      await player.stop(closing: true);
      expect(player.playback.status, 'stopped');

      player.onListeningRecord = (record) async => records.add(record);
      await player.flushListeningHistory();
      expect(records.map((r) => r.outcome), [
        'started',
        'skipped',
        'started',
        'skipped',
        'started',
        'skipped',
        'started',
        'completed',
        'started',
        'closed'
      ]);
      expect(records[1].listenedMs, 1000);
      expect(records.singleWhere((r) => r.outcome == 'completed').listenedMs,
          2000);
      expect(records.last.listenedMs, 1000);
      expect(player.pendingListeningRecordCount, 0);
      await player.flushListeningHistory();
      expect(records, hasLength(10));
    });

    test('long store failure retains bounded newest terminal history and warns',
        () async {
      player.onListeningRecord =
          (_) async => throw StateError('history store unavailable');
      const plays = PlayerController.maxPendingListeningRecords + 25;
      for (var index = 0; index < plays; index++) {
        for (final status in ['playing', 'ended']) {
          player.listeningHistory.observe(CollectionPlaybackObservation(
              trackId: 'library-track',
              occurrenceId: 'queue-$index',
              status: status,
              positionMs: status == 'playing' ? 0 : 100000,
              durationMs: 100000));
        }
      }
      expect(player.pendingListeningRecordCount,
          PlayerController.maxPendingListeningRecords);
      expect(player.droppedListeningRecordCount,
          plays * 2 - PlayerController.maxPendingListeningRecords);
      expect(player.error, contains('history events could not be retained'));
      await expectLater(player.flushListeningHistory(), throwsStateError);
      player.onListeningRecord = (record) async => records.add(record);
      await player.flushListeningHistory();
      expect(records, hasLength(PlayerController.maxPendingListeningRecords));
      expect(records.every((record) => record.outcome == 'completed'), isTrue);
      expect(records.first.occurrenceId, 'queue-25');
      expect(records.last.occurrenceId, 'queue-${plays - 1}');
      await player.flushListeningHistory();
      expect(records, hasLength(PlayerController.maxPendingListeningRecords));
    });
  });
}

class _HistoryBackend implements AudioBackend {
  Playback state = const Playback();
  List<String> paths = [];
  bool repeat = false;
  String loadStatus = 'stopped';
  double volumeValue = .7;

  Playback update({String? path, String? status, int? position}) =>
      state = Playback(
          path: path ?? state.path,
          title: 'Native title',
          status: status ?? state.status,
          positionMs: position ?? state.positionMs,
          durationMs: 100000);

  @override
  Future<Playback> load(String path) async =>
      update(path: path, status: loadStatus, position: 0);
  @override
  Future<Playback> play() async => update(
      status: 'playing',
      position: state.status == 'ended' ? 0 : state.positionMs);
  @override
  Future<Playback> pause() async => update(status: 'paused');
  @override
  Future<Playback> stop() async => update(status: 'stopped', position: 0);
  @override
  Future<Playback> seek(int ms) async =>
      update(position: ms, status: ms == 100000 ? 'ended' : state.status);
  @override
  Future<Playback> volume(double value) async {
    volumeValue = value;
    return state;
  }

  @override
  Future<Playback> snapshot() async => state;
  @override
  Future<Playback> queue(List<String> paths, bool shuffle, bool repeat) async {
    this.paths = paths;
    this.repeat = repeat;
    if (!paths.contains(state.path)) {
      return update(path: '', status: 'stopped', position: 0);
    }
    return state;
  }

  @override
  Future<Playback> next() async {
    final current = paths.indexOf(state.path);
    final index = current + 1 < paths.length ? current + 1 : (repeat ? 0 : -1);
    return index < 0
        ? state
        : update(path: paths[index], status: 'playing', position: 0);
  }

  @override
  Future<Playback> previous() async {
    final current = paths.indexOf(state.path);
    return update(
        path: paths[current > 0 ? current - 1 : 0],
        status: 'playing',
        position: 0);
  }

  @override
  Future<Playback> equalizer(
          bool enabled, double preamp, List<double> bands) async =>
      state;
  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) async =>
      state;
  @override
  Future<List<TrackMetadataProbe>> probe(List<String> paths) async => [
        for (final path in paths)
          TrackMetadataProbe(path: path, title: 'Tagged', durationMs: 100000)
      ];
}

class _FlushLibrary extends MediaLibrary {
  _FlushLibrary(Directory temporary, this.calls)
      : super(
            storage: File('${temporary.path}/library.json'),
            access:
                WindowsMediaLibraryAccess(Directory('${temporary.path}/art')),
            watch: false);
  final List<String> calls;
  @override
  Future<void> flush() async => calls.add('library.flush');
}

class _FlushRadio extends RadioLibrary {
  _FlushRadio(Directory temporary, this.calls)
      : super(File('${temporary.path}/radio.json'));
  final List<String> calls;
  @override
  Future<void> flush() async => calls.add('radio.flush');
}

class _ClosingVisualization extends VisualizationService {
  _ClosingVisualization(Directory temporary, this.calls)
      : super(
            storage: File('${temporary.path}/visualizations.json'),
            library: VisualizationLibrary(
                root: Directory('${temporary.path}/visualizations'),
                bundledDirectory: Directory('${temporary.path}/presets')));
  final List<String> calls;
  @override
  Future<void> close() async => calls.add('visualizations.close');
}
