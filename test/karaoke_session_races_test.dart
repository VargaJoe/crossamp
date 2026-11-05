import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'karaoke_session_test.dart' show KaraokeBackend;

class GatedKaraokeRepository extends KaraokeRepository {
  GatedKaraokeRepository(super.root);

  final delayStarted = Completer<void>();
  final delayRelease = Completer<void>();
  String? heldLookupPath;
  Completer<void>? lookupStarted, lookupRelease;

  @override
  Future<KaraokeSong> setDelay(String recordingId, int delayMs) async {
    delayStarted.complete();
    // Hold outside the real repository's serialized lane: the new selection's
    // lookup must be able to finish before this save is committed.
    await delayRelease.future;
    return super.setDelay(recordingId, delayMs);
  }

  void holdLookup(String path) {
    heldLookupPath = path;
    lookupStarted = Completer<void>();
    lookupRelease = Completer<void>();
  }

  @override
  Future<KaraokeSong?> lookup(String recordingPath,
      {KaraokeCancellationToken? cancellation}) async {
    if (recordingPath == heldLookupPath) {
      lookupStarted!.complete();
      await lookupRelease!.future;
    }
    return super.lookup(recordingPath, cancellation: cancellation);
  }
}

Future<void> waitForSession(
    PlayerSession session, bool Function() condition) async {
  if (condition()) return;
  final completed = Completer<void>();
  void changed() {
    if (condition() && !completed.isCompleted) completed.complete();
  }

  session.addListener(changed);
  try {
    await completed.future.timeout(const Duration(seconds: 5), onTimeout: () {
      fail('Karaoke state did not settle: ${session.karaokeSnapshot}');
    });
  } finally {
    session.removeListener(changed);
  }
}

Future<void> adoptSnapshot(PlayerController player, String path) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  do {
    // Karaoke Start can still have its automatic poll in flight. An overlapping
    // pollNow intentionally returns early, so wait for a later accepted sample.
    await player.pollNow();
    if (player.playback.path == path) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  } while (DateTime.now().isBefore(deadline));
  fail('The backend snapshot was not adopted: $path');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Pause during automatic lyric verification prevents late activation',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-karaoke-verify-pause-');
    final recording = File(p.join(directory.path, 'recording.wav'));
    await recording.writeAsBytes([1, 2, 3]);
    final repository =
        GatedKaraokeRepository(Directory(p.join(directory.path, 'lyrics')));
    await repository.importLyrics(
        recording.path, utf8.encode('[00:01]Reference'), 'reference.lrc');
    final backend = KaraokeBackend();
    final player = PlayerController(
        backend: backend,
        storage: File(p.join(directory.path, 'player.json')),
        poll: false);
    final session = PlayerSession(
        kind: 'main',
        window: null,
        rootId: 'main',
        owner: player,
        karaokeRepository: repository);
    try {
      await session.start();
      await player.addFiles([recording.path], autoplay: false);
      await session.showAuxiliary('karaoke');
      repository.holdLookup(recording.path);
      backend.calls.clear();
      final starting = session.karaokeAction('start', {});
      await repository.lookupStarted!.future;
      // Direct owner intent also covers focus/timer controls, not only UI commands.
      await player.pause();
      repository.lookupRelease!.complete();
      await starting;
      expect(player.playback.status, 'paused');
      expect(player.karaokeActive, false);
      expect(backend.calls.where((call) => call == 'play'), hasLength(1),
          reason: 'Only the requested main transport Play may start music.');
      expect(backend.calls.contains('karaoke:true'), false);
    } finally {
      if (repository.lookupRelease?.isCompleted == false) {
        repository.lookupRelease!.complete();
      }
      await session.closeAll();
      session.dispose();
      player.dispose();
      await directory.delete(recursive: true);
    }
  });
  test('changed recording bytes suppress old lyrics while music keeps playing',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-karaoke-changed-');
    final recording = File(p.join(directory.path, 'changed.wav'));
    await recording.writeAsBytes([1, 2, 3]);
    final repository =
        KaraokeRepository(Directory(p.join(directory.path, 'lyrics')));
    await repository.importLyrics(
        recording.path, utf8.encode('[00:01]Old recording'), 'old.lrc');
    final backend = KaraokeBackend();
    final player = PlayerController(
        backend: backend,
        storage: File(p.join(directory.path, 'player.json')),
        poll: false);
    final session = PlayerSession(
        kind: 'main',
        window: null,
        rootId: 'main',
        owner: player,
        karaokeRepository: repository);
    try {
      await session.start();
      await player.addFiles([recording.path], autoplay: false);
      await session.showAuxiliary('karaoke');
      expect(session.karaokeSnapshot['song'], isNotNull);
      await recording.writeAsBytes([9, 8, 7, 6]);
      backend.calls.clear();
      await session.karaokeAction('start', {});
      await waitForSession(
          session, () => session.karaokeStageSnapshot['busy'] == false);
      expect(player.playback.status, 'playing');
      expect(player.karaokeActive, false);
      expect(backend.calls.where((call) => call == 'play'), hasLength(1));
      expect(backend.calls.contains('karaoke:true'), false);
      expect(session.karaokeSnapshot['song'], isNull);
      expect(session.karaokeStageSnapshot['error'], isNull);
      expect(
          session.karaokeStageSnapshot['fallback'], 'No lyrics for this song');
    } finally {
      await session.closeAll();
      session.dispose();
      player.dispose();
      await directory.delete(recursive: true);
    }
  });
  test(
      'late delay save after automatic Next retains new song and updates content aliases',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-karaoke-races-');
    final first = File(p.join(directory.path, 'first.wav'));
    final next = File(p.join(directory.path, 'next.wav'));
    await first.writeAsBytes(List.generate(1024, (i) => i % 251));
    await next.writeAsBytes(List.generate(1024, (i) => (i + 1) % 251));
    final alias = await first.copy(p.join(directory.path, 'first-copy.wav'));
    final repository =
        GatedKaraokeRepository(Directory(p.join(directory.path, 'lyrics')));
    final firstSong = await repository.importLyrics(
        first.path, utf8.encode('[00:01]Original lyrics'), 'first.lrc');
    final nextSong = await repository.importLyrics(
        next.path, utf8.encode('[00:02]Next lyrics'), 'next.lrc');
    final backend = KaraokeBackend();
    final player = PlayerController(
        backend: backend,
        storage: File(p.join(directory.path, 'player.json')),
        poll: false);
    final session = PlayerSession(
        kind: 'main',
        window: null,
        rootId: 'main',
        owner: player,
        karaokeRepository: repository);
    Future<void>? saving;
    try {
      await session.start();
      await Future.wait([
        session.ensureMediaLibrary(),
        session.ensureRadioLibrary(),
      ]);
      player.tracks = [
        TrackItem(first.path, 'First recording'),
        TrackItem(next.path, 'Next recording'),
        TrackItem(alias.path, 'Same recording at another path'),
      ];
      player.currentIndex = 0;
      backend.update(path: first.path, status: 'playing', durationMs: 120000);
      await player.pollNow();
      // Without a mobile route callback the no-UI test keeps this surface open.
      await session.showAuxiliary('karaoke');
      expect((session.data['auxVisible'] as Map)['karaoke'], isTrue);
      await session.karaokeAction('chooseTrack', {'id': alias.path});
      expect((session.karaokeSnapshot['song'] as Map)['recordingId'],
          firstSong.recordingId);
      await session.karaokeAction('chooseTrack', {'id': first.path});
      await session.karaokeAction('start', {});
      expect(player.karaokeActive, isTrue);

      saving = session.karaokeAction('delay', {'value': 750});
      await repository.delayStarted.future;
      // A native automatic Next appears in a snapshot, independently of the
      // still-pending delay command, and triggers the session's owner listener.
      backend.update(path: next.path, status: 'playing', positionMs: 0);
      await adoptSnapshot(player, next.path);
      await waitForSession(
          session,
          () =>
              session.karaokeStageSnapshot['selectedId'] == next.path &&
              session.karaokeStageSnapshot['busy'] == false &&
              session.karaokeStageSnapshot['song'] != null);
      expect((session.karaokeStageSnapshot['song'] as Map)['recordingId'],
          nextSong.recordingId);

      repository.delayRelease.complete();
      await saving;
      expect(player.error, isNull);
      expect(session.karaokeSnapshot['error'], isNull);
      expect(session.karaokeSnapshot['selectedId'], first.path,
          reason:
              'Preparation remains independent of automatic queue advance.');
      final selectedSong = session.karaokeStageSnapshot['song'] as Map;
      expect(selectedSong['recordingId'], nextSong.recordingId);
      expect(selectedSong['assetId'], nextSong.assetId);
      expect(selectedSong['delayMs'], 0);
      expect((selectedSong['sheet'] as Map)['originalText'],
          nextSong.sheet.originalText);
      final restarted =
          KaraokeRepository(Directory(p.join(directory.path, 'lyrics')));
      expect((await restarted.lookup(first.path))!.delayMs, 750);
      expect((await restarted.lookup(alias.path))!.delayMs, 750);

      // Even an existing alias stays hidden while its bytes are reverified.
      repository.holdLookup(alias.path);
      backend.update(path: alias.path, status: 'playing', positionMs: 0);
      await adoptSnapshot(player, alias.path);
      await repository.lookupStarted!.future;
      final stage = session.data['karaokeStage'] as Map;
      expect(stage['selectedId'], alias.path);
      expect(stage['song'], isNull);
      expect(stage['busy'], isTrue);
      repository.lookupRelease!.complete();
      await waitForSession(
          session,
          () =>
              session.karaokeStageSnapshot['busy'] == false &&
              session.karaokeStageSnapshot['song'] != null);
      expect((session.karaokeStageSnapshot['song'] as Map)['delayMs'], 750);
      expect(session.karaokeSnapshot['error'], isNull);
    } finally {
      if (!repository.delayRelease.isCompleted) {
        repository.delayRelease.complete();
      }
      if (repository.lookupRelease?.isCompleted == false) {
        repository.lookupRelease!.complete();
      }
      await saving;
      await session.closeAll();
      session.dispose();
      player.dispose();
      await directory.delete(recursive: true);
    }
  });
}
