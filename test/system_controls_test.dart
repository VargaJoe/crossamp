import 'dart:async';
import 'dart:io';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/system_controls.dart';
import 'package:cross_amp/ui/queue_tools_page.dart';
import 'package:cross_amp/ui/system_controls_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;
import 'media_library_session_test.dart'
    show DelayedLibraryAccess, LibrarySession;
import 'media_library_test.dart' show song;
import 'package:cross_amp/services/media_library.dart';

class _QueueSession extends PlayerSession {
  _QueueSession(PlayerController owner)
      : super(kind: 'main', rootId: '', window: null, owner: owner) {
    data = owner.toJson();
  }
  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    await super.command(op, args);
    data = owner!.toJson();
    notifyListeners();
  }
}

class _OutputBackend extends FakeAudioBackend implements OutputAudioBackend {
  bool fail = false;
  Completer<void>? pauseGate, pauseStarted;
  @override
  Future<Playback> pause() async {
    if (pauseStarted?.isCompleted == false) pauseStarted!.complete();
    await pauseGate?.future;
    return super.pause();
  }

  @override
  Future<List<AudioOutput>> outputDevices() async =>
      [const AudioOutput('endpoint', 'Speakers')];
  @override
  Future<Playback> selectOutput(String? id) async {
    if (fail) throw StateError('Endpoint disappeared');
    calls.add('output:$id');
    return state;
  }
}

class _SystemPlayer extends PlayerController {
  _SystemPlayer({required super.backend, required super.storage})
      : super(poll: false);
  @override
  void scheduleSave() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _OutputBackend backend;
  late PlayerController player;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crossamp-system-test-');
    backend = _OutputBackend();
    player = _SystemPlayer(
        backend: backend, storage: File('${directory.path}/player.json'));
    player.tracks = [
      for (var i = 0; i < 4; i++)
        TrackItem.occurrence(
            TrackItem('track$i.wav', 'Title $i', 10000, 'Artist $i', 'Album',
                true, 'library$i'),
            'occurrence$i')
    ];
    await player.playIndex(1);
    await player.seek(const Duration(seconds: 4));
  });
  tearDown(() async {
    await player.save();
    player.dispose();
    await directory.delete(recursive: true);
  });

  test(
      'play-next imports distinct occurrences and preserves playing identity, position and library IDs',
      () async {
    await player.toggleShuffle();
    final current = player.playback.toJson();
    final item =
        const TrackItem('new.wav', 'New', 1000, '', '', true, 'new-library');
    await player.importTracks([item, item], mode: SourceAddMode.playNext);
    expect(player.playback.toJson(), current);
    expect(player.shuffle, false,
        reason: 'Play next explicitly selects queue order.');
    expect(player.tracks.map((t) => t.libraryId), [
      'library0',
      'library1',
      'new-library',
      'new-library',
      'library2',
      'library3'
    ]);
    expect(player.tracks[2].queueId, isNot(player.tracks[3].queueId));
    expect(player.tracks[1].queueId, 'occurrence1');
    expect(backend.queued[2], player.tracks[2].path);
    expect(backend.shuffled, false);
  });

  test(
      'move-next retains occurrence, stale row action is ignored, exact jump follows identity after reorder',
      () async {
    final target = player.tracks[3];
    final before = player.playback.toJson();
    await player.moveNext(3, expectedPath: target.path);
    expect(player.tracks[2], same(target));
    expect(player.playback.toJson(), before);
    final order = player.tracks.map((t) => t.path).toList();
    await player.moveNext(3, expectedPath: target.path);
    expect(player.tracks.map((t) => t.path), order);
    await player.reorder(2, 0);
    await player.jumpTo(target.path);
    expect(player.currentIndex, 0);
    expect(player.playback.path, target.path);
    expect(player.tracks[0].libraryId, 'library3');
  });

  test(
      'output changes preserve transport and failed device choice retains selected ID',
      () async {
    final before = player.playback.toJson();
    await player.selectOutput('endpoint');
    expect(player.playback.toJson(), before);
    expect(player.outputDeviceId, 'endpoint');
    backend.fail = true;
    await player.selectOutput('removed');
    expect(player.outputDeviceId, 'endpoint');
    expect(player.error, contains('disappeared'));
    expect(player.playback.toJson(), before);
  });

  test(
      'two queued system toggles each apply after the preceding transport settles',
      () async {
    final session = _QueueSession(player);
    backend.pauseGate = Completer<void>();
    backend.pauseStarted = Completer<void>();
    final first = session.command('playPause');
    await backend.pauseStarted!.future;
    final second = session.command('playPause');
    backend.pauseGate!.complete();
    await Future.wait([first, second]);
    expect(player.playback.status, 'playing');
    session.dispose();
  });

  for (final op in [
    'playPause',
    'jumpTo',
    'moveNext',
    'selectOutput',
    'seek'
  ]) {
    test('$op cancels pending library materialization before import', () async {
      final access = DelayedLibraryAccess()..files = [song];
      final library = MediaLibrary(
          storage: File('${directory.path}/library.json'),
          access: access,
          watch: false);
      final session = LibrarySession(player, library)..mediaLibrary = library;
      try {
        await library.initialize();
        await library.addSource(
            locator: 'fixture', name: 'Fixture', android: true);
        final pending =
            session.queueLibraryTracks(['a'], SourceAddMode.replaceAndPlay);
        await access.copying.future;
        await session.command(op, {
          'path': player.tracks.last.path,
          'index': 3,
          'id': 'endpoint',
          'ms': 1000
        });
        access.ready.complete();
        await pending;
        expect(player.tracks.length, 4);
        expect(player.tracks.any((t) => t.libraryId == 'a'), false);
      } finally {
        session.dispose();
        await library.flush();
        await access.changesController.close();
      }
    });
  }

  testWidgets(
      'queue track count uses the total even when search has no matches',
      (tester) async {
    await tester.runAsync(() => player.removeIndices([0, 2, 3]));
    final session = _QueueSession(player);
    addTearDown(session.dispose);
    await tester
        .pumpWidget(MaterialApp(home: QueueToolsPage(session: session)));
    expect(find.text('1 of 1 track'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump();
    expect(find.text('0 of 1 track'), findsOneWidget);
  });

  testWidgets(
      'search filters queue by metadata and jumping uses exact occurrence',
      (tester) async {
    final session = _QueueSession(player);
    await tester
        .pumpWidget(MaterialApp(home: QueueToolsPage(session: session)));
    await tester.enterText(find.byType(TextField), 'artist 3');
    await tester.pump();
    expect(find.text('1 of 4 tracks'), findsOneWidget);
    expect(find.text('Artist 0 – Title 0'), findsNothing);
    await tester.tap(find.text('Artist 3 – Title 3'));
    for (var i = 0; i < 20 && player.currentIndex != 3; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    await tester.pumpAndSettle();
    expect(player.currentIndex, 3);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
      'sleep replacement/cancel and native callbacks use shared session command lane',
      (tester) async {
    final commands = <String>[];
    const channel = MethodChannel('crossamp/system-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        channel, (call) async => {'hotkeys': true, 'hotkeyErrors': <String>[]});
    final controls = SystemControls(
        storage: File('${directory.path}/system.json'),
        channel: channel,
        platform: SystemPlatform.windows,
        command: (op, args) async {
          commands.add(op);
        });
    await tester.runAsync(controls.initialize);
    await controls.setSleepTimer(const Duration(seconds: 2));
    await controls.setSleepTimer(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 3));
    expect(commands, isEmpty);
    await controls.cancelSleepTimer();
    await tester.pump(const Duration(seconds: 2));
    expect(commands, isEmpty);
    await controls.setSleepTimer(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(commands, ['stop']);
    final event = const StandardMethodCodec()
        .encodeMethodCall(const MethodCall('command', {'op': 'playPause'}));
    await messenger.handlePlatformMessage(channel.name, event, (_) {});
    expect(commands, ['stop', 'playPause']);
    expect(controls.sleepDeadline, isNull);
    await controls.close();
    controls.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('system settings render and scroll at desktop and phone widths',
      (tester) async {
    const channel = MethodChannel('crossamp/system-ui-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel,
        (call) async => {'hotkeys': false, 'hotkeyErrors': <String>[]});
    final session = _QueueSession(player);
    final controls = SystemControls(
        storage: File('${directory.path}/system-ui.json'),
        channel: channel,
        platform: SystemPlatform.windows,
        command: session.command);
    session.systemControls = controls;
    for (final size in [const Size(560, 360), const Size(360, 640)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester
          .pumpWidget(MaterialApp(home: SystemControlsPage(session: session)));
      await tester.pumpAndSettle();
      expect(find.text('Audio output'), findsOneWidget);
      expect(find.text('System default'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      expect(find.text('Hide to tray'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    session.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });
}
