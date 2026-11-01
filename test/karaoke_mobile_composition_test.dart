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
import 'karaoke_session_test.dart' show KaraokeBackend;
import 'karaoke_session_races_test.dart' show waitForSession;
import 'skin_panels_test.dart' show mainPanel;

class _MobileSession extends PlayerSession {
  _MobileSession()
      : super(kind: 'main', window: null, rootId: 'main', owner: null) {
    data = {'karaoke': fixture(active: false)};
  }

  final commands = <String>[];
  final karaokeCommands = <String>[];

  @override
  Future<void> start() async {}

  @override
  Future<void> showAuxiliary(String panel) async =>
      onShowMobileAuxiliary?.call(panel);

  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    commands.add(op);
    if (op == 'sources') await openSourceMenu();
  }

  @override
  Future<void> karaokeAction(String op, Map<String, dynamic> args) async {
    karaokeCommands.add(op);
    final snapshot = data['karaoke'] as Map;
    if (op == 'delay') (snapshot['song'] as Map)['delayMs'] = args['value'];
    if (op == 'start') snapshot['active'] = true;
    notifyListeners();
  }

  void publishPosition(int position) {
    final timeline = (data['karaoke'] as Map)['timeline'] as Map;
    timeline['sequence'] = (timeline['sequence'] as int) + 1;
    timeline['generation'] = (timeline['generation'] as int) + 1;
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

Future<void> _view(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('karaoke-view-menu')));
  await _frame(tester);
  await tester.ensureVisible(find.text(label));
  await _frame(tester);
  await tester.tap(find
      .ancestor(
          of: find.text(label),
          matching: find
              .byWidgetPredicate((widget) => widget is PopupMenuItem<String>))
      .first);
  await _frame(tester);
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
  for (final scale in [1.0, 2.0]) {
    testWidgets(
        '320x640 text$scale combined modes keep the cue inside their viewport',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final snapshot = fixture();
      final cues = ((snapshot['song'] as Map)['sheet'] as Map)['cues'] as List;
      // These two short simultaneous lines also fit Flutter's wide Ahem test
      // glyphs. The opt-in gallery asserts the full host-font reference lyrics.
      (cues[1] as Map)['text'] = 'Go';
      (cues[2] as Map)['text'] = 'On';
      final session = _MobileSession()..data = {'karaoke': snapshot};
      addTearDown(session.dispose);
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => CrossAmpFeatureScope(
              mobile: true,
              child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!)),
          home: KaraokePage(
              session: session,
              playerBuilder: (_) => mainPanel(playback: 'paused'))));
      await _frame(tester);
      void visibleCue() {
        final surface =
            find.byKey(const ValueKey('karaoke-embedded-lyrics-viewport'));
        final bounds = tester.getRect(surface).inflate(.001);
        final cue =
            tester.getRect(find.byKey(const ValueKey('karaoke-current')));
        expect(bounds.contains(cue.topLeft) && bounds.contains(cue.bottomRight),
            isTrue,
            reason: 'viewport=$bounds current=$cue');
        expect(
            tester
                .state<ScrollableState>(find.descendant(
                    of: surface, matching: find.byType(Scrollable)))
                .position
                .pixels,
            0);
        expect(find.text('Go\nOn'), findsOneWidget);
        expect(_lyricSize(tester), 44);
        expect(find.text('Paused'), findsOneWidget);
      }

      visibleCue();
      await _view(tester, 'Player and stage');
      visibleCue();
      expect(find.byKey(const ValueKey('karaoke-main-player')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
      'More karaoke uses the real owner lifecycle through entry and close',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        SystemChannels.platform, (_) async => null);
    const system = MethodChannel('crossamp/system');
    messenger.setMockMethodCallHandler(
        system,
        (_) async => {
              'hotkeys': false,
              'hotkeyErrors': <String>[],
            });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(system, null);
    });
    late Directory directory;
    late KaraokeBackend backend;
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
      backend = KaraokeBackend();
      player = _LifecyclePlayer(backend, File('${directory.path}/player.json'));
      session = _RealMobileSession(player, repository);
      await session.start();
      await player.addFiles([recording.path], autoplay: false);
      backend.calls.clear();
    });
    try {
      final originalTrack = player.tracks.single;
      await tester
          .pumpWidget(MaterialApp(home: MainWindowPage(session: session)));
      await _frame(tester);
      await tester.runAsync(
          () => tester.tap(find.byKey(const ValueKey('mobile-more'))));
      await _frame(tester);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('mobile-karaoke')));
        await waitForSession(
            session,
            () =>
                session.panelVisible('karaoke') &&
                session.karaokeSnapshot['song'] != null);
      });
      await _frame(tester);
      expect(find.byType(KaraokePage), findsOneWidget);
      expect(session.panelVisible('karaoke'), isTrue);
      expect(player.karaokeActive, isFalse);
      expect(backend.calls, isNot(contains('play')));
      expect(backend.calls, isNot(contains('karaoke:true')));
      await _setting(tester, find.text('Start karaoke'));
      await _frame(tester);
      await tester.runAsync(() async {
        await tester.tap(find.text('Start karaoke'));
        await waitForSession(
            session, () => player.karaokeActive || player.error != null);
      });
      await _frame(tester);
      expect(player.error, isNull);
      expect(player.karaokeActive, isTrue);
      expect(player.playback.status, 'playing');
      expect(backend.calls, contains('karaoke:true'));
      expect(backend.calls, contains('play'));
      expect(player.tracks.single.path, originalTrack.path);
      expect(identical(session.owner, player), isTrue);
      backend.calls.clear();
      await tester.binding.handlePopRoute();
      await _frame(tester);
      await tester.runAsync(() => waitForSession(session,
          () => !session.panelVisible('karaoke') && !player.karaokeActive));
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing);
      expect(find.byKey(const ValueKey('mobile-menu')), findsOneWidget);
      expect(session.panelVisible('karaoke'), isFalse);
      expect(player.karaokeActive, isFalse);
      expect(player.playback.status, 'paused');
      expect(backend.calls, contains('pause'));
      expect(backend.calls, contains('karaoke:false'));
      expect(player.tracks.single.path, originalTrack.path);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => session.closeAll());
      session.dispose();
      player.dispose();
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });
  for (final imported in [false, true]) {
    testWidgets(
        '${imported ? 'imported' : 'default'} phone karaoke modes share '
        'owner actions, timing, font, delay and ordered Back at 320dp/2x',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final messenger = tester.binding.defaultBinaryMessenger;
      final platformCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));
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
                      .copyWith(textScaler: TextScaler.linear(2)),
                  child: child!)),
          home: MainWindowPage(session: session)));
      await _frame(tester);
      expect(find.byKey(const ValueKey('mobile-more')), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-focus-player')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mobile-more')));
      await _frame(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('mobile-karaoke')));
      await tester.tap(find.byKey(const ValueKey('mobile-karaoke')));
      await _frame(tester);
      expect(find.byType(KaraokePage), findsOneWidget);
      expect(find.byType(KaraokeContent), findsOneWidget);
      expect(
          find.byKey(const ValueKey('karaoke-stage-preview')), findsOneWidget);
      expect(find.byKey(const ValueKey('karaoke-main-player')), findsNothing);
      expect(find.text('Import lyrics…'), findsOneWidget);
      expect(session.commands, isEmpty);
      expect(session.karaokeCommands, isEmpty,
          reason: 'Opening karaoke never starts or switches audio.');
      await _setting(tester, find.text('Import lyrics…'));
      await tester.tap(find.text('Import lyrics…'));
      await _frame(tester);
      await _setting(tester, find.text('Start karaoke'));
      await tester.tap(find.text('Start karaoke'));
      await _frame(tester);
      await _setting(tester, find.text('Lyrics later · 50 ms'));
      await tester.tap(find.text('Lyrics later · 50 ms'));
      await _frame(tester);
      expect(session.karaokeCommands, ['import', 'start', 'delay']);
      expect(((session.data['karaoke'] as Map)['song'] as Map)['delayMs'], 50);
      await tester.ensureVisible(find.byTooltip('Larger lyrics'));
      final fontControl = tester.getSize(find.byTooltip('Larger lyrics'));
      expect(fontControl.width, greaterThanOrEqualTo(48));
      expect(fontControl.height, greaterThanOrEqualTo(48));
      await tester.tap(find.byTooltip('Larger lyrics'));
      await _frame(tester);
      const lyricSize = 48.0; // One increase from the 44px stored preference.
      expect(_lyricSize(tester), lessThanOrEqualTo(lyricSize));
      await _view(tester, 'Player and stage');
      expect(find.byKey(const ValueKey('karaoke-main-player')), findsOneWidget);
      expect(find.byType(ClassicMainPanel), findsOneWidget);
      expect(find.text('Import lyrics…'), findsNothing);
      expect(
          find.byKey(const ValueKey('karaoke-stage-preview')), findsOneWidget);
      expect(_lyricSize(tester), lyricSize);
      final playerSize =
          tester.getSize(find.byKey(const ValueKey('karaoke-main-player')));
      final stageBounds =
          tester.getRect(find.byKey(const ValueKey('karaoke-stage-preview')));
      final lyricBounds =
          tester.getRect(find.byKey(const ValueKey('karaoke-current')));
      expect(stageBounds.contains(lyricBounds.topLeft), isTrue);
      expect(stageBounds.contains(lyricBounds.bottomRight), isTrue,
          reason:
              'At 320dp/2x the main player leaves room for current lyrics.');
      expect(playerSize.width / playerSize.height, closeTo(275 / 116, .001));
      await tester.tap(find.byTooltip('Play'));
      await _frame(tester);
      expect(session.commands, ['play'],
          reason: 'The compact main transport still calls the shared session.');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await _frame(tester);
      expect(tester.takeException(), isNull);
      await _view(tester, 'Settings and stage');
      expect(find.byKey(const ValueKey('karaoke-main-player')), findsNothing);
      expect(find.text('Import lyrics…'), findsOneWidget);
      expect(
          find.byKey(const ValueKey('karaoke-stage-preview')), findsOneWidget);
      expect(_lyricSize(tester), lessThanOrEqualTo(lyricSize));
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await _frame(tester);
      await _view(tester, 'Player and stage');
      await _view(tester, 'Fullscreen stage');
      expect(find.byType(CrossAmpPage), findsNothing);
      expect(find.byType(ClassicMainPanel), findsNothing);
      expect(find.text('Import lyrics…'), findsNothing);
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      expect(_lyricSize(tester), lyricSize);
      session.publishPosition(6000);
      await _frame(tester);
      expect(find.text('Final line'), findsOneWidget,
          reason: 'The fullscreen stage follows fresh owner timeline anchors.');
      expect(_lyricSize(tester), lyricSize);
      await tester.binding.handlePopRoute();
      await _frame(tester);
      expect(find.byType(KaraokePage), findsOneWidget);
      expect(find.byKey(const ValueKey('karaoke-main-player')), findsOneWidget);
      expect(_lyricSize(tester), lessThanOrEqualTo(lyricSize));
      expect(((session.data['karaoke'] as Map)['song'] as Map)['delayMs'], 50);
      expect(session.karaokeCommands, ['import', 'start', 'delay']);
      await tester.binding.handlePopRoute();
      await _frame(tester);
      expect(find.byType(KaraokePage), findsNothing);
      expect(find.byKey(const ValueKey('mobile-menu')), findsOneWidget);
      expect(session.commands, ['play']);
      expect(
          platformCalls.any((call) =>
              call.method == 'SystemChrome.setEnabledSystemUIMode' &&
              call.arguments.toString().contains('edgeToEdge')),
          isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
