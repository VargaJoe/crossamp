import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/window_layout.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

class StaticSession extends PlayerSession {
  StaticSession(PlayerController owner)
      : super(kind: 'main', rootId: '', window: null, owner: owner);
  @override
  Future<void> start() async => data = owner!.toJson();
}

class NoSaveController extends PlayerController {
  NoSaveController(AudioBackend backend, File storage)
      : super(backend: backend, storage: storage, poll: false);
  @override
  void scheduleSave() {}
}

class BalancedBackend extends FakeAudioBackend implements BalanceAudioBackend {
  @override
  Future<Playback> balance(double value) async {
    calls.add('balance:$value');
    return state = state.copyWith(balance: value);
  }
}

void main() {
  late Directory directory;
  late BalancedBackend backend;
  late PlayerController player;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crossamp-classic-');
    backend = BalancedBackend();
    player = PlayerController(
        backend: backend,
        storage: File('${directory.path}/state.json'),
        poll: false);
  });
  tearDown(() async {
    player.dispose();
    await directory.delete(recursive: true);
  });

  test('batch removal publishes once and preserves the playing source',
      () async {
    player.tracks = [
      for (var i = 0; i < 5; i++) TrackItem('song$i.mp3', 'Song $i')
    ];
    await player.playIndex(3);
    backend.update(positionMs: 4567);
    await player.pollNow();
    backend.calls.clear();
    await player.removeIndices([0, 2, 0],
        expectedPaths: ['song0.mp3', 'song2.mp3', 'song0.mp3']);
    expect(player.tracks.map((t) => t.path),
        ['song1.mp3', 'song3.mp3', 'song4.mp3']);
    expect(backend.calls, ['queue']);
    expect(player.currentIndex, 1);
    expect(player.playback.status, 'playing');
    expect(player.playback.positionMs, 4567);
  });
  test('stale batch selection cannot remove a different row', () async {
    player.tracks = [
      const TrackItem('a.mp3', 'A'),
      const TrackItem('b.mp3', 'B')
    ];
    await player.removeIndices([0], expectedPaths: ['b.mp3']);
    expect(player.tracks.length, 2);
    expect(backend.calls, isEmpty);
  });
  testWidgets(
      'batch callback validates rendered rows rather than newer session data',
      (tester) async {
    // This fixture hosts the playlist inline in the non-desktop player. Its
    // stale rendered-row callback remains under test in the portrait layout.
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final renderedPlayer = NoSaveController(backend, player.storage);
    renderedPlayer.tracks = [
      const TrackItem('a.mp3', 'A'),
      const TrackItem('b.mp3', 'B')
    ];
    final session = StaticSession(renderedPlayer);
    session.data = renderedPlayer.toJson();
    await tester
        .pumpWidget(MaterialApp(home: MainWindowPage(session: session)));
    await tester.pump();
    await tester.tap(find.text('1. A'));
    await tester.pump(const Duration(milliseconds: 350));
    renderedPlayer.tracks = [
      const TrackItem('new.mp3', 'New'),
      const TrackItem('b.mp3', 'B')
    ];
    session.data =
        renderedPlayer.toJson(); // Broadcast before the frame rebuild.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(renderedPlayer.tracks.map((t) => t.path), ['new.mp3', 'b.mp3']);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
    renderedPlayer.dispose();
  });
  test('playlist occurrences retain duplicates and survive persistence',
      () async {
    const entry = TrackItem('same.mp3', 'Same song');
    await player
        .importTracks([entry, entry], mode: SourceAddMode.appendKeepState);
    expect(player.tracks.map((t) => t.locator), ['same.mp3', 'same.mp3']);
    expect(player.tracks.map((t) => t.path).toSet().length, 2);
    expect(player.playback.status, 'stopped');
    expect(backend.calls.where((c) => c.startsWith('load:')), isEmpty);
    final restored =
        player.tracks.map((t) => TrackItem.fromJson(t.toJson())).toList();
    expect(restored.map((t) => t.path), player.tracks.map((t) => t.path));
    expect(() => TrackItem.fromJson({...entry.toJson(), 'queueId': 'bad:id'}),
        throwsFormatException);
  });
  test('failed playlist queue publish preserves existing entries', () async {
    player.tracks = [const TrackItem('old.mp3', 'Old')];
    backend.failQueue = true;
    await player.importTracks([const TrackItem('new.mp3', 'New')],
        mode: SourceAddMode.replaceAndPlay);
    expect(player.tracks.single.locator, 'old.mp3');
    expect(player.error, contains('Queue unavailable'));
  });
  test(
      'restoration keeps imported titles and source addition reuses an occurrence',
      () async {
    final local = File('${directory.path}/song.mp3');
    await local.writeAsBytes([1]);
    final remote = MediaSource.remote('https://example.test/radio');
    await player.importTracks([
      TrackItem(local.path, 'Winamp title'),
      TrackItem.fromSource(remote, 'Joe rádiója')
    ], mode: SourceAddMode.appendKeepState);
    await player.addSource(remote, mode: SourceAddMode.appendKeepState);
    await player.addFiles([local.path], mode: SourceAddMode.appendKeepState);
    expect(player.tracks.length, 2);
    await player.save();
    final restored = PlayerController(
        backend: BalancedBackend(), storage: player.storage, poll: false);
    try {
      await restored.initialize();
      expect(restored.tracks.first.displayTitle, 'Winamp title');
      expect(restored.tracks.last.displayTitle, 'Joe rádiója');
      expect(restored.tracks.first.queueId, player.tracks.first.queueId);
    } finally {
      restored.dispose();
    }
  });
  test('playing imported remote occurrence preserves its Winamp title',
      () async {
    await player.importTracks([
      TrackItem.fromSource(MediaSource.remote('https://example.test/radio'),
          'Joe kedvenc rádiója')
    ], mode: SourceAddMode.replaceAndPlay);
    expect(player.tracks.single.title, 'Joe kedvenc rádiója');
    await player.pollNow();
    expect(player.playback.title, 'Joe kedvenc rádiója');
  });
  test('balance applies to backend and rejects invalid values', () async {
    await player.setBalance(-1);
    expect(player.playback.balance, -1);
    await player.setEqualizer(enabled: true);
    expect(player.playback.balance, -1);
    await player.setBalance(double.nan);
    expect(player.playback.balance, -1);
    expect(player.error, contains('Balance'));
  });
  test('balance and two dimensional playlist size restore safely', () async {
    await player.storage.writeAsString(jsonEncode(
        {'balance': 0.4, 'playlistWidth': 480, 'playlistHeight': 330}));
    await player.initialize();
    expect(player.playback.balance, 0.4);
    expect(player.playlistWidth, 480);
    expect(player.playlistHeight, 330);
    expect(normalizePlaylistWidth(double.infinity), 275);
    expect(normalizePlaylistWidth(100), 275);
    expect(restoreBalance(double.nan), 0);
    player.setPlaylistSize(520, 400);
    await player.save();
    final saved = jsonDecode(await player.storage.readAsString()) as Map;
    expect(saved['playlistWidth'], 520);
    expect(saved['playlistHeight'], 400);
    expect(saved.containsKey('latestError'), false);
  });
  test('dismissed native error stays dismissed through repeated snapshots',
      () async {
    backend.state = const Playback(
        path: 'crossamp-live:http://example.test/radio',
        error: 'Connection lost');
    await player.pollNow();
    expect(player.error, 'Connection lost');
    player.dismissError();
    await player.pollNow();
    expect(player.error, isNull);
    expect(player.latestError, 'Connection lost');
    backend.state = const Playback();
    await player.pollNow();
    backend.state = const Playback(
        path: 'crossamp-live:http://example.test/radio',
        error: 'Connection lost');
    await player.pollNow();
    expect(player.error, 'Connection lost');
  });
  testWidgets('error expires and remains available in Last error details',
      (tester) async {
    player.reportError('Failed source');
    await tester.pump(const Duration(seconds: 12));
    expect(player.error, isNull);
    expect(player.latestError, 'Failed source');
    final session =
        PlayerSession(kind: 'main', rootId: '', window: null, owner: player);
    session.data = player.toJson();
    expect(
        session
            .buildMenu()
            .items!
            .any((i) => i.label == 'Last error details...'),
        true);
    session.dispose();
  });
  testWidgets('long messages are selectable and scrollable in readable dialog',
      (tester) async {
    tester.view.physicalSize = const Size(560, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final message = List.filled(
            80, 'A long diagnostic message with the source and next steps.')
        .join('\n');
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => MessageDetailsDialog(message: message)),
                child: const Text('Open')))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.text('Bezárás'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Bezárás'));
    await tester.pumpAndSettle();
  });
}
