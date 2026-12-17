import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/collection_file_editor.dart';
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_feature_host.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:cross_amp/services/remote_collection_file_editor.dart';
import 'package:cross_amp/services/system_controls.dart';
import 'package:cross_amp/ui/desktop_feature_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/radio_center.dart';
import 'package:cross_amp/ui/system_controls_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'media_library_test.dart' show FixtureLibraryAccess, song, second;
import 'player_controller_test.dart' show FakeAudioBackend;

class _OwnerSession extends PlayerSession {
  _OwnerSession(PlayerController player, this.library, this.radio)
      : super(kind: 'main', window: null, rootId: 'main', owner: player);
  final MediaLibrary library;
  final RadioLibrary radio;
  final opened = <String>[];
  int dialogs = 0;
  @override
  bool get desktop => true;
  @override
  Future<void> start() async {}
  @override
  Future<MediaLibrary> ensureMediaLibrary() async => library;
  @override
  Future<RadioLibrary> ensureRadioLibrary() async => radio;
  @override
  Future<void> showAuxiliary(String panel) async => opened.add(panel);
  @override
  Future<T> withReadableDialog<T>(Future<T> Function() show) async {
    dialogs++;
    return show();
  }
}

class _StageSession extends PlayerSession {
  _StageSession(PlayerController player)
      : super(kind: 'main', window: null, rootId: 'main', owner: player);
  @override
  bool get desktop => true;
}

class _ChildSession extends PlayerSession {
  _ChildSession(this.host)
      : super(kind: 'queueTools', window: null, rootId: 'main', owner: null);
  final PlayerFeatureHost host;
  final commands = <String>[];
  Future<void>? pendingCommand;
  int closes = 0, resizeStarts = 0, resizeUpdates = 0, resizeEnds = 0;
  @override
  bool get desktop => true;
  @override
  bool get started => true;
  @override
  Future<void> close() async => closes++;
  @override
  Future<void> command(String op, [Map<String, dynamic> args = const {}]) =>
      pendingCommand = _performCommand(op, args);
  Future<void> _performCommand(String op, Map<String, dynamic> args) async {
    commands.add(op);
    await host.session.command(op, args);
    data = host.session.owner!.toJson();
    notifyListeners();
  }

  @override
  Future<void> beginAuxiliaryResize(Offset pointer) async => resizeStarts++;
  @override
  Future<void> updateAuxiliaryResize(Offset pointer) async => resizeUpdates++;
  @override
  Future<void> endAuxiliaryResize() async => resizeEnds++;
  @override
  Future<Map<String, dynamic>> featureRequest(String feature, String operation,
          [Map<String, dynamic> arguments = const {}]) =>
      host.handle(feature, operation, arguments);
}

class _RealHttpOverrides extends HttpOverrides {}

class _RadioVisibilitySession extends PlayerSession {
  _RadioVisibilitySession()
      : super(kind: 'radioCenter', window: null, rootId: 'main', owner: null);
  bool visible = true;
  @override
  bool panelVisible(String panel) => visible;
}

class _PendingCatalog extends RadioCatalog {
  final result = Completer<List<RadioStation>>();
  bool cancelled = false;
  @override
  Future<List<RadioStation>> search(RadioSearch query) => result.future;
  @override
  void cancel() {
    cancelled = true;
    if (!result.isCompleted) result.completeError(const RadioSearchCancelled());
  }
}

class _SystemRootSession extends PlayerSession {
  _SystemRootSession(SystemControls controls)
      : super(
            kind: 'systemControls', window: null, rootId: 'main', owner: null) {
    systemControls = controls;
  }
  final commands = <String>[];
  @override
  Future<List<AudioOutput>> outputDevices() async => [];
  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    commands.add(op);
  }
}

class _UiPlayer extends PlayerController {
  _UiPlayer(AudioBackend backend, File storage)
      : super(backend: backend, storage: storage, poll: false);
  @override
  void scheduleSave() {}
}

class _BlockingAccess extends FixtureLibraryAccess {
  Completer<void>? resolving, releaseGate;
  @override
  Future<String> resolve(LibraryTrack track) async {
    resolving?.complete();
    await releaseGate?.future;
    return super.resolve(track);
  }
}

class _LoopbackFeatureRpc {
  _LoopbackFeatureRpc(this.host);
  final PlayerFeatureHost host;
  final client = HttpOverrides.runWithHttpOverrides(
      () => HttpClient(), _RealHttpOverrides());
  late HttpServer server;
  final operations = <String>[];
  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      try {
        final message =
            jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final feature = message['feature'] as String;
        final operation = message['operation'] as String;
        operations.add('$feature/$operation');
        final response = await host.handle(feature, operation,
            Map<String, dynamic>.from(message['arguments'] as Map));
        request.response.write(jsonEncode(response));
      } catch (error) {
        request.response.statusCode = 400;
        request.response.write(jsonEncode({'error': '$error'}));
      }
      await request.response.close();
    });
  }

  Future<Map<String, dynamic>> call(
      String feature, String operation, Map<String, dynamic> arguments) async {
    final request =
        await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
    request.write(jsonEncode(
        {'feature': feature, 'operation': operation, 'arguments': arguments}));
    final response = await request.close();
    final result = Map<String, dynamic>.from(
        jsonDecode(await utf8.decoder.bind(response).join()) as Map);
    if (response.statusCode != 200) throw StateError(result['error'] as String);
    return result;
  }

  Future<void> close() async {
    client.close(force: true);
    await server.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _BlockingAccess access;
  late MediaLibrary library;
  late RadioLibrary radio;
  late FakeAudioBackend backend;
  late PlayerController player;
  late _OwnerSession session;
  late PlayerFeatureHost host;
  late _LoopbackFeatureRpc rpc;
  final tagWrites = <String>[];
  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('crossamp-feature-components-');
    access = _BlockingAccess()..files = [song, second];
    library = MediaLibrary(
        storage: File('${directory.path}/library.json'),
        access: access,
        watch: false);
    radio = RadioLibrary(File('${directory.path}/radio.json'));
    backend = FakeAudioBackend();
    player = PlayerController(
        backend: backend,
        storage: File('${directory.path}/player.json'),
        poll: false);
    await player.initialize();
    backend.calls.clear();
    await library.initialize();
    await library.addSource(locator: 'fixture', name: 'Music', android: false);
    await radio.initialize();
    session = _OwnerSession(player, library, radio);
    session.mediaLibrary = library;
    session.radioLibrary = radio;
    session.data = player.toJson();
    tagWrites.clear();
    host = PlayerFeatureHost(session,
        fileEditor: CollectionFileEditor(
            isWindows: true,
            isAndroid: false,
            writer: (
                {required path,
                required title,
                required artist,
                required album,
                required genre,
                year,
                artworkPath,
                required removeArtwork}) async {
              tagWrites.add('$path:$title');
            }));
    rpc = _LoopbackFeatureRpc(host);
    await rpc.start();
  });
  tearDown(() async {
    host.dispose();
    await rpc.close();
    await player.save();
    session.dispose();
    player.dispose();
    await library.flush();
    await radio.flush();
    await access.changesController.close();
    await directory.delete(recursive: true);
  });

  test(
      'JSON loopback keeps collection CRUD/rules/history/relink/file editing and queue in the single owner',
      () async {
    final mirror = RemoteMediaLibrary(
        request: (op, args) => rpc.call('mediaLibrary', op, args),
        active: () => false);
    addTearDown(mirror.dispose);
    await mirror.initialize();
    expect(mirror.query(search: 'artist jazz 2026').single.id, song.id);
    await mirror.toggleFavorite(song.id);
    await mirror.setRating(song.id, 4);
    final list =
        await mirror.savePlaylist('Evening', [second.id, song.id, second.id]);
    final smart = await mirror.saveSmartList('Rated',
        [const SmartRule(SmartField.rating, SmartOperator.atLeast, '4')]);
    expect(mirror.smartTracks(smart).single.id, song.id);
    final now = DateTime.now();
    await library.recordListening(
        trackId: song.id,
        occurrenceId: 'heard',
        outcome: 'completed',
        startedAt: now.subtract(const Duration(seconds: 1)),
        endedAt: now,
        listenedMs: 1000);
    await mirror.refresh();
    expect(mirror.history.single.occurrenceId, 'heard');
    expect(mirror.playlists.single.trackIds, [second.id, song.id, second.id]);
    await rpc.call('mediaLibrary', 'queue', {
      'ids': [song.id],
      'addMode': SourceAddMode.appendKeepState.name
    });
    expect(player.tracks.single.libraryId, song.id);
    expect(access.resolved, [song.id]);
    expect(backend.calls.where((c) => c == 'queue').length, 1);
    final editor = RemoteCollectionFileEditor(
        (op, args) => rpc.call('mediaLibrary', op, args));
    await editor.writeTags(song,
        title: 'New title', artist: 'Artist', album: 'Album', genre: 'Jazz');
    expect(tagWrites, ['${song.locator}:New title']);
    await mirror.deleteSmartList(smart);
    await mirror.deletePlaylist(list);
    access.files = [second];
    await mirror.rescan(force: true);
    expect(mirror.available(mirror.track(song.id)!), false);
    await mirror.relink(song.id, second.id);
    expect(mirror.track(song.id)!.locator, second.locator);
    await expectLater(
        editor.writeTags(song,
            title: 'Stale editor',
            artist: 'Artist',
            album: 'Album',
            genre: 'Jazz'),
        throwsStateError);
    expect(tagWrites, ['${song.locator}:New title']);
    expect(mirror.stats(song.id).rating, 4);
    expect(mirror.history.single.trackId, song.id);
    expect(player.tracks.single.locator, song.locator);
    final saved = jsonDecode(await library.storage.readAsString()) as Map;
    expect((saved['tracks'] as List).length, 1);
    expect(
        rpc.operations.where((o) => o == 'mediaLibrary/writeTags').length, 2);
    expect(mirror.playlists, isEmpty);
    expect(mirror.smartLists, isEmpty);
  });

  test(
      'JSON loopback radio changes persist only in the owner and unchanged snapshots stay small',
      () async {
    final mirror = RemoteRadioLibrary(
        request: (op, args) => rpc.call('radioCenter', op, args),
        active: () => false);
    addTearDown(mirror.dispose);
    await mirror.initialize();
    final station = RadioStation.manual(
        name: 'Fixture radio', url: 'https://example.test/stream');
    await mirror.saveManual(station);
    await mirror.toggleFavorite(station);
    await mirror.recordPlayed(station);
    expect(radio.favorites.single.id, station.id);
    expect(mirror.history.single.id, station.id);
    final snapshot = radio.featureSnapshot();
    final unchanged = await rpc
        .call('radioCenter', 'snapshot', {'revision': snapshot['revision']});
    expect(unchanged, {'revision': snapshot['revision'], 'unchanged': true});
    await mirror.clearHistory();
    await mirror.removeManual(station.id);
    expect(mirror.history, isEmpty);
    expect(mirror.manualStations, isEmpty);
    final saved = jsonDecode(await radio.storage.readAsString()) as Map;
    expect((saved['favorites'] as List).length, 1);
  });

  test(
      'system mirror installs no second timer and owner deadline survives closing the mirror',
      () async {
    final controls = SystemControls(
        storage: File('${directory.path}/system.json'),
        platform: SystemPlatform.other,
        command: (op, args) async {
          await player.stop();
        });
    session.systemControls = controls;
    final mirror = RemoteSystemControls(
        request: (op, args) => rpc.call('systemControls', op, args),
        active: () => false);
    await mirror.initialize();
    await mirror.setSleepTimer(const Duration(seconds: 1));
    expect(mirror.sleepDeadline!.millisecondsSinceEpoch,
        controls.sleepDeadline!.millisecondsSinceEpoch);
    mirror.dispose();
    expect(controls.sleepDeadline, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(backend.calls.where((c) => c == 'stop').length, 1);
  });

  testWidgets(
      'all six desktop callbacks open components without a pushed route or readable-dialog geometry',
      (tester) async {
    final root = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: root, home: MainWindowPage(session: session)));
    await tester.pump();
    final before = tester.getRect(find.byType(MainWindowPage));
    for (final action in [
      session.onRadioCenter!,
      session.onMediaLibrary!,
      session.onQueueTools!,
      session.onSystemControls!,
      session.onDeviceLink!,
      session.onAbout!
    ]) {
      await action();
      await tester.pump();
      expect(root.currentState!.canPop(), false);
      expect(tester.getRect(find.byType(MainWindowPage)), before);
    }
    expect(session.opened, [
      'radioCenter',
      'mediaLibrary',
      'queueTools',
      'systemControls',
      'deviceLink',
      'about'
    ]);
    expect(session.dialogs, 0);
    expect(backend.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'child feature renders actual queue actions and exposes native component close/resize',
      (tester) async {
    final uiPlayer = _UiPlayer(backend, player.storage)
      ..tracks = [const TrackItem('song.wav', 'Test queue item')];
    final uiOwner = _OwnerSession(uiPlayer, library, radio);
    final uiHost = PlayerFeatureHost(uiOwner);
    final child = _ChildSession(uiHost)..data = uiPlayer.toJson();
    addTearDown(uiPlayer.dispose);
    addTearDown(uiOwner.dispose);
    addTearDown(uiHost.dispose);
    addTearDown(child.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DesktopFeaturePage(session: child)));
    await tester.pump();
    expect(find.text('Test queue item'), findsOneWidget);
    final page = tester.widget<CrossAmpPage>(find.byType(CrossAmpPage));
    expect(page.title, contains('Queue'));
    await tester.tap(find.widgetWithText(ListTile, 'Test queue item'));
    await tester.pumpAndSettle();
    expect(child.commands, ['jumpTo']);
    expect(uiPlayer.currentIndex, 0,
        reason: 'backend=${backend.calls}; ownerError=${uiPlayer.error}');
    expect(backend.calls.where((c) => c == 'load:song.wav').length, 1);
    final pointer = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('auxiliary-resize'))),
        kind: PointerDeviceKind.mouse);
    await pointer.moveBy(const Offset(20, 10));
    await pointer.up();
    expect(child.resizeStarts, 1);
    expect(child.resizeUpdates, greaterThanOrEqualTo(1));
    expect(child.resizeEnds, 1);
    final close = find.byKey(const ValueKey('auxiliary-close'));
    expect(close, findsOneWidget);
    await tester.tap(close);
    expect(child.closes, 1);
    await tester.pumpWidget(const SizedBox());
  });

  test(
      'detaching and reattaching stage broadcasts presentation state and retains karaoke owner',
      () async {
    final stage = _StageSession(player);
    addTearDown(stage.dispose);
    player.tracks.clear();
    await stage.showAuxiliary('karaoke');
    player.karaokeActive = true;
    await stage.karaokeAction('stage', {});
    expect((stage.data['karaoke'] as Map)['stageDetached'], true);
    await stage.karaokeAction('attachStage', {});
    expect((stage.data['karaoke'] as Map)['stageDetached'], false);
    expect(stage.panelVisible('karaoke'), true);
    expect(player.karaokeActive, true);
    expect(backend.calls, isEmpty);
    player.karaokeActive = false;
  });

  test('disposed media mirror ignores an outstanding owner snapshot', () async {
    final reply = Completer<Map<String, dynamic>>();
    final mirror = RemoteMediaLibrary(
        request: (_, __) => reply.future, active: () => false);
    var notifications = 0;
    mirror.addListener(() => notifications++);
    final loading = mirror.initialize();
    mirror.dispose();
    reply.complete(library.featureSnapshot());
    await loading;
    expect(notifications, 0);
    expect(mirror.tracks, isEmpty);
  });

  test(
      'closing the library component cancels owner queue materialization before audio import',
      () async {
    access.resolving = Completer<void>();
    access.releaseGate = Completer<void>();
    final queue = rpc.call('mediaLibrary', 'queue', {
      'ids': [song.id],
      'addMode': SourceAddMode.replaceAndPlay.name
    });
    await access.resolving!.future;
    await session.command('hide', {'panel': 'mediaLibrary'});
    access.releaseGate!.complete();
    await queue;
    expect(player.tracks, isEmpty);
    expect(backend.calls, isEmpty);
  });

  test('a delayed library poll cannot replace the newer action snapshot',
      () async {
    final delayed = Completer<Map<String, dynamic>>();
    var snapshots = 0;
    final mirror = RemoteMediaLibrary(
        active: () => false,
        request: (op, args) async {
          if (op == 'snapshot' && ++snapshots == 2) return delayed.future;
          return host.handle('mediaLibrary', op, args);
        });
    addTearDown(mirror.dispose);
    await mirror.initialize();
    final old = library.featureSnapshot();
    final poll = mirror.refresh();
    await mirror.toggleFavorite(song.id);
    delayed.complete(old);
    await poll;
    expect(mirror.isFavorite(song.id), true);
  });

  testWidgets('Hide to tray preserves the native component root for reopening',
      (tester) async {
    final controls = SystemControls(
        storage: File('${directory.path}/tray.json'),
        platform: SystemPlatform.windows,
        command: (_, __) async {})
      ..available = true;
    final child = _SystemRootSession(controls);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator, home: SystemControlsPage(session: child)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Hide to tray'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Hide to tray'));
    await tester.pumpAndSettle();
    expect(child.commands, ['hideToTray']);
    expect(navigator.currentState!.canPop(), false);
    expect(find.byType(SystemControlsPage), findsOneWidget);
    // A tray restore reveals the retained component tree, rather than an empty
    // navigator. The native owner is responsible for actual OS visibility.
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator, home: SystemControlsPage(session: child)));
    await tester.pumpAndSettle();
    expect(find.byType(SystemControlsPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    child.dispose();
  });

  testWidgets(
      'hiding a retained native radio component cancels its pending catalog search',
      (tester) async {
    final child = _RadioVisibilitySession();
    final catalog = _PendingCatalog();
    await tester.pumpWidget(MaterialApp(
        home: RadioCenterPage(
            library: radio,
            session: child,
            catalog: catalog,
            onAdd: (_, __) async {})));
    await tester.tap(find.byTooltip('Search stations'));
    await tester.pump();
    expect(find.byTooltip('Cancel search'), findsOneWidget);
    child.visible = false;
    child.notifyListeners();
    await tester.pump();
    expect(catalog.cancelled, true);
    expect(find.byTooltip('Search stations'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    child.dispose();
    catalog.dispose();
  });
}
