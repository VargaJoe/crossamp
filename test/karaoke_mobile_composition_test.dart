import 'dart:ui' as ui;
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/skin/skin_panels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'karaoke_content_test.dart' show fixture;
import 'player_controller_test.dart' show FakeAudioBackend;
import 'karaoke_session_races_test.dart' show waitForSession;

class _MobileSession extends PlayerSession {
  _MobileSession()
      : super(kind: 'main', window: null, rootId: 'main', owner: null) {
    data = {
      'karaoke': fixture(),
      'karaokeStage': fixture(),
      'eqVisible': true,
      'playlistVisible': true
    };
  }
  final commands = <String>[];
  final karaokeCommands = <String>[];
  bool _stageVisible = false;
  @override
  bool get mobileKaraokeVisible => _stageVisible;
  @override
  Future<void> setMobileKaraokeVisible(bool value) async {
    _stageVisible = value;
    notifyListeners();
  }

  @override
  Future<void> start() async {}
  @override
  Future<void> showAuxiliary(String panel) async {
    await onShowMobileAuxiliary?.call(panel);
  }

  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    commands.add(op);
    if (op == 'sources') await openSourceMenu();
    if (op == 'equalizer') data['eqVisible'] = !flag('eqVisible');
    if (op == 'playlist') data['playlistVisible'] = !flag('playlistVisible');
    if (op == 'hide') {
      if (args['panel'] == 'equalizer') data['eqVisible'] = false;
      if (args['panel'] == 'playlist') data['playlistVisible'] = false;
    }
    notifyListeners();
  }

  @override
  Future<void> visualizationAction(String op, Map<String, dynamic> args) async {
    data['visualizations'] = {
      'opened': true,
      'state': {'ready': true, 'running': true, 'textureId': 19}
    };
    notifyListeners();
  }

  @override
  Future<void> karaokeAction(String op, Map<String, dynamic> args) async {
    karaokeCommands.add(op);
    if (op == 'delay' || op == 'displayDelay') {
      for (final key in ['karaoke', 'karaokeStage']) {
        final value = data[key] as Map;
        if (op == 'delay') (value['song'] as Map)['delayMs'] = args['value'];
        if (op == 'displayDelay') value['displayDelayMs'] = args['value'];
      }
    }
    notifyListeners();
  }

  void publishPosition(int position, {bool newGeneration = true}) {
    final timeline = (data['karaokeStage'] as Map)['timeline'] as Map;
    timeline['sequence'] = (timeline['sequence'] as int) + 1;
    if (newGeneration) {
      timeline['generation'] = (timeline['generation'] as int) + 1;
    }
    timeline['positionMs'] = position;
    notifyListeners();
  }
}

class _RealMobileSession extends PlayerSession {
  _RealMobileSession(PlayerController player, KaraokeRepository repository)
      : super(
            kind: 'main',
            window: null,
            rootId: 'main',
            owner: player,
            karaokeRepository: repository);

  @override
  Future<void> start() async {
    if (!started) await super.start();
  }
}

class _LifecyclePlayer extends PlayerController {
  _LifecyclePlayer(AudioBackend backend, File storage)
      : super(backend: backend, storage: storage, poll: false);

  @override
  void scheduleSave() {}
}

SkinImageCache _skin(ui.Image image) => SkinImageCache(
      mainBmp: image,
      cbuttons: image,
      titleBar: image,
      posBar: image,
      numbers: image,
      playPaus: image,
      shufRep: image,
      volume: image,
      balance: image,
      eqMain: image,
      pledit: image,
      monoster: image,
      text: image,
      playlistNormal: const Color(0xffffcc44),
      playlistCurrent: const Color(0xffaaddff),
      playlistBackground: const Color(0xff221122),
      playlistSelectedBackground: const Color(0xff553355),
    );

Future<void> _frame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _navigate(WidgetTester tester, String key) async {
  if (const {
    'mobile-visualization-settings',
    'mobile-karaoke-settings',
    'mobile-system-controls',
    'mobile-device-link',
    'mobile-transition-settings',
    'mobile-skin-settings',
    'mobile-system-logs',
    'mobile-about',
  }.contains(key)) {
    await tester.tap(find.byKey(const Key('mobile-more')));
    await _frame(tester);
  }
  await tester.ensureVisible(find.byKey(Key(key)));
  await _frame(tester);
  await tester.tap(find.byKey(Key(key)));
  await _frame(tester);
}

void _visibleCue(WidgetTester tester, {bool fullscreen = false}) {
  final surface = find.byKey(ValueKey(fullscreen
      ? 'karaoke-fullscreen-lyrics-viewport'
      : 'karaoke-embedded-lyrics-viewport'));
  final bounds = tester.getRect(surface).inflate(.001);
  final cue = tester.getRect(find.byKey(const ValueKey('karaoke-current')));
  expect(
      bounds.contains(cue.topLeft) && bounds.contains(cue.bottomRight), isTrue,
      reason: 'viewport=$bounds current=$cue');
  expect(
      tester
          .state<ScrollableState>(
              find.descendant(of: surface, matching: find.byType(Scrollable)))
          .position
          .pixels,
      0);
}

Future<void> _setting(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(target, 180,
      scrollable: find.descendant(
          of: find.byKey(const ValueKey('karaoke-settings-scroll')),
          matching: find.byType(Scrollable)));
  await tester.ensureVisible(target);
  await _frame(tester);
}

double _lyricSize(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
    .style!
    .fontSize!;

void main() {
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (_) async => null));
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  testWidgets('primary and More inventories match the mobile roles exactly',
      (tester) async {
    final session = _MobileSession();
    addTearDown(session.dispose);
    await tester
        .pumpWidget(MaterialApp(home: MainWindowPage(session: session)));
    await _frame(tester);
    final primary = find.descendant(
        of: find.byType(IconButtonTheme).first,
        matching: find.byType(IconButton));
    expect(
        tester.widgetList<IconButton>(primary).map((button) => button.tooltip),
        [
          'Main player',
          'Fullscreen player',
          'Playlist',
          'Equalizer',
          'Visualization',
          'Fullscreen visualizer',
          'Karaoke',
          'Fullscreen karaoke',
          'More'
        ]);
    expect(find.byKey(const Key('mobile-more')), findsOneWidget);
    expect(find.byKey(const Key('mobile-menu')), findsNothing);
    expect(find.byTooltip('Player menu'), findsOneWidget,
        reason: 'The original compact player retains its menu.');
    await tester.tap(find.byKey(const Key('mobile-more')));
    await _frame(tester);
    expect(
        tester
            .widgetList<PopupMenuItem<String>>(
                find.byType(PopupMenuItem<String>))
            .map((item) => item.value)
            .toList(),
        [
          'settings',
          'karaokeSettings',
          'systemControls',
          'deviceLink',
          'transitions',
          'skins',
          'systemLogs',
          'about',
        ]);
    final labels = tester
        .widgetList<Text>(find.descendant(
            of: find.byType(SingleChildScrollView).last,
            matching: find.byType(Text)))
        .map((text) => text.data)
        .whereType<String>();
    expect(labels, [
      'Visualization settings',
      'Karaoke settings',
      'System controls',
      'Device link',
      'Transition between tracks',
      'Skins',
      'System logs',
      'About CrossAmp',
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('root stage and settings fit 320x640 text$scale',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final session = _MobileSession();
      addTearDown(session.dispose);
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: MainWindowPage(session: session)));
      await _frame(tester);
      await tester.tap(find.byKey(const Key('mobile-karaoke-view')));
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing);
      expect(find.byType(ClassicMainPanel), findsOneWidget);
      expect(find.byKey(const Key('mobile-karaoke-surface')), findsOneWidget);
      expect(find.text('Import lyrics…'), findsNothing);
      _visibleCue(tester);
      await _navigate(tester, 'mobile-karaoke-settings');
      expect(find.byType(KaraokePage), findsOneWidget);
      expect(find.text('Import lyrics…'), findsOneWidget);
      expect(find.byKey(const Key('karaoke-view-menu')), findsNothing);
      expect(find.text('Start karaoke'), findsNothing);
      expect(find.byKey(const Key('karaoke-current'), skipOffstage: false),
          findsOneWidget,
          reason: 'Only the visible settings stage exists.');
      _visibleCue(tester);
      await tester.binding.handlePopRoute();
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing);
      _visibleCue(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final imported in [false, true]) {
    testWidgets(
        '${imported ? 'imported' : 'default'} roles preserve timing, font, calibration and direct Back',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.purple, BlendMode.src);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(300, 200);
      picture.dispose();
      addTearDown(image.dispose);
      final session = _MobileSession()..skin = imported ? _skin(image) : null;
      addTearDown(session.dispose);
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => CrossAmpFeatureScope(
              skin: session.skin,
              mobile: true,
              child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!)),
          home: MainWindowPage(session: session)));
      await _frame(tester);
      await tester.tap(find.byKey(const Key('mobile-karaoke-view')));
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing);
      expect(session.flag('eqVisible'), false);
      expect(session.flag('playlistVisible'), false);
      expect(session.karaokeCommands, isEmpty);
      expect(session.commands.where((op) => op == 'play'), isEmpty);
      await tester.tap(find.byTooltip('Larger lyrics'));
      await _frame(tester);
      final rootSize = _lyricSize(tester);
      await _navigate(tester, 'mobile-karaoke-settings');
      await _setting(tester, find.text('Lyrics later · 50 ms'));
      await tester.tap(find.text('Lyrics later · 50 ms'));
      await _frame(tester);
      expect(session.karaokeCommands, ['delay']);
      // Settings selection can change without replacing the playing stage.
      final settings = session.data['karaoke'] as Map;
      settings['selectedId'] = 'another-track';
      settings['track'] = {
        'id': 'another-track',
        'title': 'Other prepared song'
      };
      session.publishPosition(6000);
      await _frame(tester);
      expect(find.text('Final line'), findsOneWidget);
      expect(find.text('Reference song'), findsOneWidget);
      await tester.tap(find.byTooltip('Enter fullscreen'));
      await _frame(tester);
      await _frame(tester);
      expect(find.text('Import lyrics…'), findsNothing);
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      expect(find.byKey(const Key('karaoke-current'), skipOffstage: false),
          findsOneWidget);
      expect(find.byType(ClassicMainPanel), findsNothing);
      await tester.binding.handlePopRoute();
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing,
          reason: 'Fullscreen Back goes directly to the root embedded stage.');
      expect(find.byKey(const Key('mobile-karaoke-surface')), findsOneWidget);
      expect(
          tester
              .widget<KaraokeContent>(find.byType(KaraokeContent))
              .presentationController!
              .fontSize,
          48);
      expect(((session.data['karaokeStage'] as Map)['song'] as Map)['delayMs'],
          50);
      await _navigate(tester, 'mobile-karaoke-fullscreen');
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      await tester.tap(find.byTooltip('Larger lyrics'));
      await _frame(tester);
      await tester.tap(find.byTooltip('Exit fullscreen'));
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing);
      expect(_lyricSize(tester), greaterThanOrEqualTo(rootSize));
      // Main, playlist, EQ and visualization cancel the lower stage mode.
      await tester.tap(find.byKey(const Key('mobile-focus-playlist')));
      await _frame(tester);
      expect(session.mobileKaraokeVisible, false);
      expect(find.byType(ClassicPlaylistPanel), findsOneWidget);
      expect(
          tester
              .widget<IconButton>(find.byKey(const Key('mobile-karaoke-view')))
              .color,
          Colors.grey);
      await tester.tap(find.byKey(const Key('mobile-karaoke-view')));
      await _frame(tester);
      await _navigate(tester, 'mobile-focus-equalizer');
      expect(session.mobileKaraokeVisible, false);
      expect(find.byType(ClassicEqualizerPanel), findsOneWidget);
      await tester.tap(find.byKey(const Key('mobile-karaoke-view')));
      await _frame(tester);
      await tester.tap(find.byKey(const Key('mobile-visualization-view')));
      await _frame(tester);
      expect(session.mobileKaraokeVisible, false);
      expect(find.byKey(const Key('mobile-karaoke-surface')), findsNothing);
      await tester.tap(find.byKey(const Key('mobile-karaoke-view')));
      await _frame(tester);
      expect(
          tester
              .widget<IconButton>(
                  find.byKey(const Key('mobile-visualization-view')))
              .color,
          Colors.grey);
      await tester.tap(find.byKey(const Key('mobile-player-view')));
      await _frame(tester);
      expect(session.mobileKaraokeVisible, false);
      expect(
          tester
              .widget<IconButton>(find.byKey(const Key('mobile-player-view')))
              .color,
          Colors.white);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'ordinary root Play activates real owner karaoke; route changes never start or pause audio',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const system = MethodChannel('crossamp/system');
    messenger.setMockMethodCallHandler(
        system, (_) async => {'hotkeys': false, 'hotkeyErrors': <String>[]});
    addTearDown(() => messenger.setMockMethodCallHandler(system, null));
    late Directory directory;
    late FakeAudioBackend backend;
    late _LifecyclePlayer player;
    late _RealMobileSession session;
    await tester.runAsync(() async {
      directory =
          await Directory.systemTemp.createTemp('crossamp-mobile-owner-');
      final recording = File('${directory.path}/recording.wav');
      await recording.writeAsBytes([1, 2, 3, 4]);
      final repository =
          KaraokeRepository(Directory('${directory.path}/lyrics'));
      await repository.importLyrics(recording.path,
          utf8.encode('[00:00]Owner lifecycle lyrics'), 'fixture.lrc');
      backend = FakeAudioBackend();
      player = _LifecyclePlayer(backend, File('${directory.path}/player.json'));
      session = _RealMobileSession(player, repository);
      await session.start();
      await player.addFiles([recording.path], autoplay: false);
      player.setPanel('equalizer', true);
      player.setPanel('playlist', true);
      backend.calls.clear();
    });
    try {
      await tester
          .pumpWidget(MaterialApp(home: MainWindowPage(session: session)));
      await _frame(tester);
      expect(session.flag('eqVisible'), true);
      expect(session.flag('playlistVisible'), true);
      // This is the original player menu's session entry point, which bypasses
      // the toolbar's selection callback and must still synchronize skin flags.
      late Future<void> originalMenuSettingsClosed;
      await tester.runAsync(() async {
        originalMenuSettingsClosed = session.showAuxiliary('karaoke');
        await waitForSession(
            session,
            () =>
                session.panelVisible('karaoke') &&
                session.karaokeSnapshot['busy'] == false);
      });
      await _frame(tester);
      for (var attempt = 0; attempt < 30; attempt++) {
        if (find.byType(KaraokePage).evaluate().isNotEmpty) break;
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await _frame(tester);
      }
      expect(find.byType(KaraokePage), findsOneWidget);
      expect(session.mobileKaraokeVisible, true);
      expect(session.flag('eqVisible'), false);
      expect(session.flag('playlistVisible'), false);
      await tester.binding.handlePopRoute();
      await _frame(tester);
      await tester.runAsync(() => originalMenuSettingsClosed);
      await _frame(tester);
      await tester.runAsync(
          () => tester.tap(find.byKey(const Key('mobile-focus-playlist'))));
      await _frame(tester);
      expect(session.mobileKaraokeVisible, false);
      expect(session.flag('playlistVisible'), true);
      expect(find.byType(ClassicPlaylistPanel), findsOneWidget,
          reason:
              'The first Playlist tap after original-menu karaoke shows it.');
      await tester.runAsync(
          () => tester.tap(find.byKey(const Key('mobile-karaoke-view'))));
      await _frame(tester);
      expect(session.mobileKaraokeVisible, true);
      expect(player.karaokeActive, false);
      expect(backend.calls, isNot(contains('play')));
      expect(find.byType(KaraokePage), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Play'));
        await waitForSession(
            session, () => player.karaokeActive || player.error != null);
      });
      await _frame(tester);
      expect(player.error, isNull);
      expect(player.karaokeActive, true);
      expect(player.playback.status, 'playing');
      expect(backend.calls.where((op) => op == 'play'), hasLength(1));
      expect(backend.calls, isNot(contains('pause')));
      expect(backend.calls.any((op) => op.startsWith('transition:original:')),
          true);
      backend.calls.clear();
      // Dispatch the rendered popup's actual async callback in the real IO
      // zone. Popup animation coverage above uses ordinary widget taps.
      final dynamic more = tester
          .widget<PopupMenuButton<String>>(find.byKey(const Key('mobile-more')))
          .onSelected;
      await tester.runAsync(() async {
        more('karaokeSettings');
        await waitForSession(
            session,
            () =>
                session.panelVisible('karaoke') &&
                session.karaokeSnapshot['busy'] == false &&
                session.karaokeSnapshot['song'] != null);
      });
      await _frame(tester);
      for (var attempt = 0; attempt < 30; attempt++) {
        if (find.byType(KaraokePage).evaluate().isNotEmpty) break;
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await _frame(tester);
      }
      expect(find.byType(KaraokePage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _frame(tester);
      await tester.runAsync(() =>
          waitForSession(session, () => !session.panelVisible('karaoke')));
      await _frame(tester);
      late Future<void> fullscreenClosed;
      await tester.runAsync(() async {
        final dynamic fullscreen = tester
            .widget<IconButton>(
                find.byKey(const Key('mobile-karaoke-fullscreen')))
            .onPressed;
        fullscreenClosed = fullscreen() as Future<void>;
      });
      // The genuine repository check may still be awaiting file IO after the
      // callback returns. Advance real IO and route frames until it appears.
      for (var attempt = 0; attempt < 30; attempt++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await _frame(tester);
        if (find.byTooltip('Exit fullscreen').evaluate().isNotEmpty) break;
      }
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      expect(
          backend.calls.where(
              (op) => op == 'play' || op == 'pause' || op.startsWith('load:')),
          isEmpty);
      await tester.tap(find.byTooltip('Show playback controls'));
      await _frame(tester);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Pause'));
        await waitForSession(session, () => player.playback.status == 'paused');
      });
      await _frame(tester);
      expect(player.karaokeActive, true);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Play'));
        await waitForSession(
            session, () => player.playback.status == 'playing');
      });
      await _frame(tester);
      expect(backend.calls.where((op) => op == 'pause'), hasLength(1));
      expect(backend.calls.where((op) => op == 'play'), hasLength(1));
      expect(backend.calls.where((op) => op.startsWith('load:')), isEmpty,
          reason: 'Stage transport shares the already-loaded main owner.');
      backend.calls.clear();
      await tester.binding.handlePopRoute();
      await _frame(tester);
      await tester.runAsync(() => fullscreenClosed);
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing);
      expect(player.playback.status, 'playing');
      expect(player.karaokeActive, true);
      expect(
          backend.calls.where(
              (op) => op == 'play' || op == 'pause' || op.startsWith('load:')),
          isEmpty);
      await tester.runAsync(
          () => tester.tap(find.byKey(const Key('mobile-player-view'))));
      await _frame(tester);
      await tester
          .runAsync(() => waitForSession(session, () => !player.karaokeActive));
      await _frame(tester);
      expect(player.karaokeActive, false);
      expect(player.playback.status, 'playing');
      expect(backend.calls, isNot(contains('pause')));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => session.closeAll());
      session.dispose();
      player.dispose();
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });
}
