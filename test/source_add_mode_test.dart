import 'dart:async';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'player_controller_test.dart' show FakeAudioBackend;

enum _Input { files, folder, httpMedia, liveStream }

enum _InitialState { playing, paused, stopped, empty }

class _ImportBackend extends FakeAudioBackend {
  bool failProbe = false;
  Completer<void>? probeStarted, probeGate;

  @override
  Future<List<TrackMetadataProbe>> probe(List<String> paths) async {
    probeStarted?.complete();
    await probeGate?.future;
    if (failProbe) throw StateError('Metadata unavailable');
    return super.probe(paths);
  }
}

void main() {
  late Directory directory;
  late _ImportBackend backend;
  late PlayerController player;
  late List<String> oldPaths, filePaths, folderPaths;
  late String folder, unsupported;
  final http = MediaSource.remote('https://example.test/music/song.mp3',
      kind: SourceKind.httpMedia);
  final live = MediaSource.remote('https://example.test/radio/live');

  Future<String> createFile(String relative) async {
    final file = File(p.join(directory.path, relative));
    await file.parent.create(recursive: true);
    await file.writeAsBytes([0, 1, 2, 3]);
    return p.normalize(file.absolute.path);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crossamp-add-mode-');
    backend = _ImportBackend();
    player = PlayerController(
        backend: backend,
        storage: File(p.join(directory.path, 'settings', 'player.json')),
        poll: false);
    oldPaths = [
      await createFile('old/one.mp3'),
      await createFile('old/two.wav'),
    ];
    // File selection retains the supplied order; folder selection sorts paths.
    filePaths = [
      await createFile('picked/z.FLAC'),
      await createFile('picked/a.mp3'),
    ];
    folder = p.join(directory.path, 'folder');
    folderPaths = [
      await createFile('folder/z.ogg'),
      await createFile('folder/nested/a.wav'),
    ]..sort();
    unsupported = await createFile('folder/notes.txt');
    await player.initialize();
    backend.calls.clear();
  });

  tearDown(() async {
    await player.save();
    player.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> prepare(_InitialState initial) async {
    if (initial != _InitialState.empty) {
      await player.addFiles(oldPaths);
      await player.playIndex(1);
      await player.seek(const Duration(seconds: 17));
      if (initial == _InitialState.paused) await player.pause();
      if (initial == _InitialState.stopped) await player.stop();
    }
    backend.calls.clear();
    backend.probeCalls = 0;
  }

  List<String> importedPaths(_Input input) => switch (input) {
        _Input.files => filePaths,
        _Input.folder => folderPaths,
        _Input.httpMedia => [http.wire],
        _Input.liveStream => [live.wire],
      };

  Future<void> add(_Input input, SourceAddMode mode) => switch (input) {
        // Each explicit mode must override the contradictory legacy argument.
        _Input.files => player.addFiles(filePaths,
            autoplay: !mode.startsPlayback, mode: mode),
        _Input.folder => player.addFolder(folder, mode: mode),
        _Input.httpMedia =>
          player.addSource(http, autoplay: !mode.startsPlayback, mode: mode),
        _Input.liveStream =>
          player.addSource(live, autoplay: !mode.startsPlayback, mode: mode),
      };

  for (final input in _Input.values) {
    for (final mode in SourceAddMode.values) {
      for (final initial in _InitialState.values) {
        test('${input.name}: ${mode.name} from ${initial.name}', () async {
          await prepare(initial);
          final before = player.playback.toJson();
          final selected = player.currentIndex;
          final existing = player.tracks.map((track) => track.path).toList();
          final imported = importedPaths(input);

          await add(input, mode);

          final expected = [
            if (mode != SourceAddMode.replaceAndPlay) ...existing,
            ...imported,
          ];
          expect(player.error, isNull);
          expect(player.tracks.map((track) => track.path), expected);
          expect(backend.queued, expected);
          expect(backend.probeCalls,
              input == _Input.files || input == _Input.folder ? 1 : 0,
              reason: 'Remote addition must not invoke local metadata probes.');
          if (mode == SourceAddMode.appendKeepState) {
            expect(player.playback.toJson(), before);
            expect(player.currentIndex, selected);
            expect(backend.calls, ['queue']);
            expect(backend.state.path, before['path']);
            expect(backend.state.status, before['status']);
            expect(backend.state.positionMs, before['positionMs']);
          } else {
            expect(player.playback.path, imported.first);
            expect(player.playback.status, 'playing');
            expect(player.playback.positionMs, 0);
            expect(player.currentIndex,
                mode == SourceAddMode.replaceAndPlay ? 0 : existing.length);
            expect(backend.calls, ['queue', 'load:${imported.first}', 'play']);
          }
          if (input == _Input.httpMedia || input == _Input.liveStream) {
            final track = player.tracks.last;
            expect(
                track.source.kind,
                input == _Input.httpMedia
                    ? SourceKind.httpMedia
                    : SourceKind.liveStream);
            if (input == _Input.liveStream) expect(track.durationMs, 0);
          }
        });
      }

      test(
          '${input.name}: ${mode.name} retains committed state on queue failure',
          () async {
        await prepare(_InitialState.playing);
        final tracks = player.tracks;
        final playback = player.playback;
        final selected = player.currentIndex;
        final queued = List<String>.of(backend.queued);
        backend.failQueue = true;

        await add(input, mode);

        expect(player.error, contains('Queue unavailable'));
        expect(player.tracks, same(tracks));
        expect(player.playback, same(playback));
        expect(player.currentIndex, selected);
        expect(backend.queued, queued);
        expect(backend.calls, ['queue']);
      });
    }
  }

  for (final invalid in ['empty', 'missing', 'unsupported']) {
    test('replacement files: $invalid import preserves playback and old queue',
        () async {
      await prepare(_InitialState.playing);
      final before = player.playback.toJson();
      final tracks = player.tracks;
      final paths = switch (invalid) {
        'empty' => <String>[],
        'missing' => [p.join(directory.path, 'missing.mp3')],
        _ => [unsupported],
      };

      await player.addFiles(paths, mode: SourceAddMode.replaceAndPlay);

      expect(player.error, contains('No new supported audio files'));
      expect(player.tracks, same(tracks));
      expect(player.playback.toJson(), before);
      expect(player.currentIndex, 1);
      expect(backend.queued, oldPaths);
      expect(backend.calls, isEmpty);
      expect(backend.probeCalls, 0);
    });

    test('replacement folder: $invalid import preserves playback and old queue',
        () async {
      await prepare(_InitialState.paused);
      final before = player.playback.toJson();
      final tracks = player.tracks;
      final path = p.join(directory.path, 'invalid-folder');
      if (invalid != 'missing') await Directory(path).create();
      if (invalid == 'unsupported') {
        await File(p.join(path, 'notes.txt')).writeAsString('not audio');
      }

      await player.addFolder(path, mode: SourceAddMode.replaceAndPlay);

      expect(
          player.error,
          contains(invalid == 'missing'
              ? 'Could not scan folder'
              : 'No new supported audio files'));
      expect(player.tracks, same(tracks));
      expect(player.playback.toJson(), before);
      expect(player.currentIndex, 1);
      expect(backend.queued, oldPaths);
      expect(backend.calls, isEmpty);
      expect(backend.probeCalls, 0);
    });
  }

  test('replacement is published only after metadata import completes',
      () async {
    await prepare(_InitialState.playing);
    final tracks = player.tracks;
    final before = player.playback.toJson();
    backend.probeStarted = Completer<void>();
    backend.probeGate = Completer<void>();
    final addition =
        player.addFiles(filePaths, mode: SourceAddMode.replaceAndPlay);
    try {
      await backend.probeStarted!.future;
      expect(player.tracks, same(tracks));
      expect(player.playback.toJson(), before);
      expect(backend.queued, oldPaths);
      expect(backend.calls, isEmpty);
    } finally {
      backend.probeGate!.complete();
      await addition;
    }
    expect(player.tracks.map((track) => track.path), filePaths);
    expect(player.playback.path, filePaths.first);
    expect(player.playback.status, 'playing');
  });

  test(
      'failed replacement metadata import preserves the old queue and playback',
      () async {
    await prepare(_InitialState.playing);
    final tracks = player.tracks;
    final before = player.playback.toJson();
    backend.failProbe = true;

    await player.addFiles(filePaths, mode: SourceAddMode.replaceAndPlay);

    expect(player.error, contains('Metadata unavailable'));
    expect(player.tracks, same(tracks));
    expect(player.playback.toJson(), before);
    expect(player.currentIndex, 1);
    expect(backend.queued, oldPaths);
    expect(backend.calls, isEmpty);
  });

  for (final fromFolder in [false, true]) {
    test(
        'per-file probe error rejects the entire replacement: folder=$fromFolder',
        () async {
      await prepare(_InitialState.playing);
      final badPath = fromFolder ? folderPaths.last : filePaths.last;
      backend.metadata[badPath] = TrackMetadataProbe(
          path: badPath,
          title: '',
          durationMs: 0,
          error: 'unsupported audio payload');
      final before = player.playback.toJson();
      final tracks = player.tracks;
      if (fromFolder) {
        await player.addFolder(folder, mode: SourceAddMode.replaceAndPlay);
      } else {
        await player.addFiles(filePaths, mode: SourceAddMode.replaceAndPlay);
      }
      expect(player.error, contains('The current queue was kept'));
      expect(player.tracks, same(tracks));
      expect(player.playback.toJson(), before);
      expect(player.currentIndex, 1);
      expect(backend.queued, oldPaths);
      expect(backend.calls, isEmpty);
    });
  }

  test('replacement files accept old paths and play the first imported row',
      () async {
    await prepare(_InitialState.playing);
    final imported = [oldPaths.first, filePaths.first, oldPaths.last];

    await player.addFiles(imported, mode: SourceAddMode.replaceAndPlay);

    expect(player.error, isNull);
    expect(player.tracks.map((track) => track.path), imported);
    expect(backend.queued, imported);
    expect(player.currentIndex, 0);
    expect(player.playback.path, oldPaths.first);
    expect(player.playback.positionMs, 0);
    expect(backend.calls, ['queue', 'load:${oldPaths.first}', 'play']);
  });

  for (final source in [http, live]) {
    test(
        'replacement of existing ${source.kind.name} removes other rows and plays',
        () async {
      await prepare(_InitialState.playing);
      await player.addSource(source, mode: SourceAddMode.appendKeepState);
      backend.calls.clear();
      backend.probeCalls = 0;

      await player.addSource(source, mode: SourceAddMode.replaceAndPlay);

      expect(player.error, isNull);
      expect(player.tracks.single.path, source.wire);
      expect(backend.queued, [source.wire]);
      expect(player.currentIndex, 0);
      expect(player.playback.path, source.wire);
      expect(player.playback.status, 'playing');
      expect(backend.calls, ['queue', 'load:${source.wire}', 'play']);
      expect(backend.probeCalls, 0);
    });
  }

  test(
      'folder legacy default plays an empty queue and preserves a populated one',
      () async {
    await player.addFolder(folder);
    expect(player.playback.path, folderPaths.first);
    expect(player.playback.status, 'playing');
    await player.seek(const Duration(seconds: 17));
    await player.pause();
    final before = player.playback.toJson();
    backend.calls.clear();

    await player.addFolder(p.join(directory.path, 'picked'));

    final sortedFiles = List<String>.of(filePaths)..sort();
    expect(player.tracks.map((track) => track.path),
        [...folderPaths, ...sortedFiles]);
    expect(player.playback.toJson(), before);
    expect(backend.calls, ['queue']);
  });
}
