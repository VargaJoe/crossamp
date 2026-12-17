import 'dart:async';
import 'dart:ui' show SemanticsFlag;

import 'package:contextual_menu/contextual_menu.dart' as menus;
import 'package:cross_amp/ui/mobile/mobile_player_menu.dart';
import 'package:cross_amp/ui/about_page.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/mobile/mobile_skin_composition.dart';
import 'package:cross_amp/ui/mobile/mobile_skin_focus.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/skin/skin_panels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class PhoneFixture extends ChangeNotifier {
  bool eqVisible = true, playlistVisible = true, shaded = false;
  bool visualizationReady = true;
  String? error, transitionNotice;
  int plays = 0, pauses = 0, stops = 0, sources = 0, menusOpened = 0;
  int visualizationStarts = 0, settingsOpened = 0;
  Future<void> Function(bool)? visibilityCallback;
  Future<void> Function()? openVisualizationCallback;
  Future<void> Function()? menuCallback;
  double volume = .5, balance = 0;
  Duration seek = Duration.zero;
  final visibility = <bool>[];
  final fullscreen = <bool>[];
  final bands = List<double>.filled(10, 0);

  void update(VoidCallback change) {
    change();
    notifyListeners();
  }

  Widget player(BuildContext context) => ClassicMainPanel(
      seekIdentity: 'phone-track',
      title: 'Song',
      position: const Duration(seconds: 15),
      duration: const Duration(minutes: 4),
      playback: 'stopped',
      volume: volume,
      balance: balance,
      eqVisible: eqVisible,
      playlistVisible: playlistVisible,
      shaded: shaded,
      remaining: false,
      onPlay: () => update(() => plays++),
      onPause: () => update(() => pauses++),
      onStop: () => update(() => stops++),
      onPrevious: () {},
      onNext: () {},
      onOpenSources: () => update(() => sources++),
      onToggleEq: () => update(() => eqVisible = !eqVisible),
      onTogglePlaylist: () => update(() => playlistVisible = !playlistVisible),
      onOpenMenu: () async {
        if (!((ModalRoute.of(context)?.isCurrent) ?? true)) return;
        menusOpened++;
        await menuCallback?.call();
      },
      onMinimize: () {},
      onClose: () {},
      onToggleShade: () => update(() => shaded = !shaded),
      onToggleTime: () {},
      onDrag: () {},
      onVolumeChanged: (value) => update(() => volume = value),
      onBalanceChanged: (value) => update(() => balance = value),
      onSeek: (value) => update(() => seek = value));

  Widget equalizer(BuildContext context) => ClassicEqualizerPanel(
      bands: bands,
      preamp: 0,
      enabled: true,
      shaded: shaded,
      onDrag: () {},
      onClose: () => update(() => eqVisible = false),
      onToggleShade: () => update(() => shaded = !shaded),
      onReset: () => update(() => bands.fillRange(0, 10, 0)),
      onEnabledChanged: (_) {},
      onPreampChanged: (_) {},
      onBandChanged: (index, value) => update(() => bands[index] = value));

  Widget playlist(BuildContext context) => ClassicPlaylistPanel(
          entries: [
            for (var i = 0; i < 50; i++)
              PlaylistEntryView(id: '$i', title: 'Song $i')
          ],
          currentIndex: 0,
          shaded: shaded,
          onDrag: () {},
          onClose: () => update(() => playlistVisible = false),
          onToggleShade: () => update(() => shaded = !shaded),
          onAddFiles: () => sources++,
          onAddFolder: () => sources++,
          onAddStream: () => sources++,
          onClear: () {},
          onPlayIndex: (_) => update(() => plays++),
          onRemoveIndex: (_) {},
          onReorder: (_, __) {});

  Widget host({double fontScale = 1}) => MaterialApp(
      theme: CrossAmpTheme.material,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(fontScale),
              padding: const EdgeInsets.fromLTRB(12, 24, 8, 16)),
          child: child!),
      home: AnimatedBuilder(
          animation: this,
          builder: (context, _) => MobileSkinComposition(
              animation: this,
              playerBuilder: player,
              equalizerBuilder: equalizer,
              playlistBuilder: playlist,
              visualizationBuilder: (_) => const ColoredBox(
                  key: Key('fixture-visualization'), color: Colors.deepPurple),
              eqVisible: eqVisible,
              playlistVisible: playlistVisible,
              shaded: shaded,
              visualizationReady: visualizationReady,
              error: error,
              transitionNotice: transitionNotice,
              onShowError: () {},
              onDismissError: () => update(() => error = null),
              onDismissTransition: () => update(() => transitionNotice = null),
              onOpenMenu: () async {
                menusOpened++;
                await menuCallback?.call();
              },
              onToggleEqualizer: () async =>
                  update(() => eqVisible = !eqVisible),
              onTogglePlaylist: () async =>
                  update(() => playlistVisible = !playlistVisible),
              onHidePanels: () async => update(() {
                    eqVisible = false;
                    playlistVisible = false;
                  }),
              onOpenVisualization: () async {
                visualizationStarts++;
                await openVisualizationCallback?.call();
              },
              onVisualizationSettings: () async => settingsOpened++,
              onVisualizationFullscreen: (value) async => fullscreen.add(value),
              onVisualizationVisibility: (value) async {
                visibility.add(value);
                await visibilityCallback?.call(value);
              })));
}

class RetryVisualizationSession extends PlayerSession {
  RetryVisualizationSession()
      : super(kind: 'main', window: null, rootId: 'main', owner: null);

  final actions = <String>[];
  final commands = <String>[];

  @override
  Future<void> start() async {
    // A native renderer may have exited while the visualizer view stays open.
    data = {
      'auxVisible': {'visualization': true},
      'visualizations': {'opened': false, 'state': <String, dynamic>{}},
    };
  }

  @override
  Future<void> command(String op,
          [Map<String, dynamic> args = const {}]) async =>
      commands.add(op);

  @override
  Future<void> visualizationAction(String op, Map<String, dynamic> args) async {
    actions.add(op);
    data['visualizations'] = {
      'opened': true,
      'error': 'Retry fixture',
      'state': {'ready': false, 'running': true, 'textureId': -1},
    };
    notifyListeners();
  }
}

class MobileNavigationSession extends RetryVisualizationSession {
  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    if (op == 'sources') {
      await openSourceMenu();
    } else {
      commands.add(op);
    }
  }

  @override
  menus.Menu buildMenu() => menus.Menu(items: [
        menus.MenuItem(
            label: 'Open media from menu', onClick: (_) => openSourceMenu()),
        menus.MenuItem(
            label: 'About CrossAmp · licenses & privacy',
            onClick: (_) => onAbout?.call()),
      ]);
}

Future<void> viewport(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> openMore(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('mobile-more')));
  await routeFrame(tester);
}

Future<void> navigationAction(WidgetTester tester, String key) async {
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
    await openMore(tester);
  }
  await tester.ensureVisible(find.byKey(Key(key)));
  await routeFrame(tester);
  await tester.tap(find.byKey(Key(key)));
  await routeFrame(tester);
}

Future<void> routeFrame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Offset skinPoint(WidgetTester tester, Finder panel, Offset point) =>
    (tester.renderObject(panel) as RenderBox).localToGlobal(point);

void expectEntirePanel(WidgetTester tester, Finder panel, Finder viewport) {
  final box = tester.renderObject(panel) as RenderBox;
  final topLeft = box.localToGlobal(Offset.zero);
  final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero));
  final bounds = tester.getRect(viewport);
  expect(topLeft.dx, greaterThanOrEqualTo(bounds.left - .01));
  expect(topLeft.dy, greaterThanOrEqualTo(bounds.top - .01));
  expect(bottomRight.dx, lessThanOrEqualTo(bounds.right + .01));
  expect(bottomRight.dy, lessThanOrEqualTo(bounds.bottom + .01));
  expect((bottomRight.dx - topLeft.dx) / (bottomRight.dy - topLeft.dy),
      closeTo(box.size.width / box.size.height, .001));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final scale in [1.0, 2.0]) {
    for (final selected in [false, true]) {
      testWidgets(
          'settings labels align and EQ remains a direct toggle at text$scale selected=$selected',
          (tester) async {
        await viewport(tester, const Size(430, 800));
        final semantics = tester.ensureSemantics();
        final fixture = PhoneFixture()..eqVisible = selected;
        addTearDown(fixture.dispose);
        await tester.pumpWidget(fixture.host(fontScale: scale));
        await tester.tap(find.byKey(const Key('mobile-more')));
        await routeFrame(tester);
        const labels = [
          'Visualization settings',
          'Karaoke settings',
          'System controls',
          'Device link',
          'Transition between tracks',
          'Skins',
          'System logs',
          'About CrossAmp',
        ];
        final left = tester.getTopLeft(find.text(labels.first)).dx;
        for (final label in labels) {
          await tester.ensureVisible(find.text(label));
          await routeFrame(tester);
          expect(tester.getTopLeft(find.text(label)).dx, closeTo(left, .001),
              reason: '$label must share the menu label inset.');
          final item = find.ancestor(
              of: find.text(label),
              matching: find.byType(PopupMenuItem<String>));
          expect(tester.getSize(item).height, greaterThanOrEqualTo(48));
        }
        expect(find.byType(PopupMenuItem<String>), findsNWidgets(8));
        final extraActions = tester
            .widgetList<PopupMenuItem<String>>(
                find.byType(PopupMenuItem<String>))
            .skip(2);
        expect(extraActions.every((item) => !item.enabled), isTrue,
            reason: 'Extra actions require a host callback.');
        await tester.binding.handlePopRoute();
        await routeFrame(tester);
        final equalizer = tester
            .getSemantics(find.byKey(const Key('mobile-focus-equalizer')));
        expect(equalizer.hasFlag(SemanticsFlag.hasToggledState), isTrue);
        expect(equalizer.hasFlag(SemanticsFlag.isToggled), selected);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        semantics.dispose();
      });
    }
  }
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => messenger.setMockMethodCallHandler(
      SystemChannels.platform, (_) async => null));
  tearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  for (final width in [320.0, 360.0, 430.0]) {
    testWidgets('$width dp portrait preserves panels and uniform geometry',
        (tester) async {
      await viewport(tester, Size(width, 800));
      final fixture = PhoneFixture();
      addTearDown(fixture.dispose);
      await tester.pumpWidget(fixture.host());
      await tester.pump();
      expect(
          tester.getSize(find.byType(ClassicMainPanel)), const Size(275, 116));
      expect(tester.getSize(find.byType(ClassicEqualizerPanel)),
          const Size(275, 116));
      final mainSize =
          tester.getSize(find.byKey(const Key('mobile-player-surface')));
      final eqSize =
          tester.getSize(find.byKey(const Key('mobile-equalizer-surface')));
      expect(mainSize, eqSize);
      expect(mainSize.width / mainSize.height, closeTo(275 / 116, .001));
      final top =
          tester.getTopLeft(find.byKey(const Key('mobile-player-surface')));
      expect(top.dx, greaterThanOrEqualTo(12));
      expect(top.dy, greaterThanOrEqualTo(24));
      expect(find.byType(ClassicPlaylistPanel), findsOneWidget);
      final playlistSize = tester.getSize(find.byType(ClassicPlaylistPanel));
      expect(playlistSize.width, 275);
      expect(playlistSize.height, greaterThanOrEqualTo(116));
      final fit = tester.widgetList<FittedBox>(find.byType(FittedBox));
      expect(fit.every((box) => box.fit != BoxFit.fill), isTrue);
      await tester.tap(find.byTooltip('Play'));
      await tester.pump();
      expect(fixture.plays, 1);
      await tester.tap(find.byTooltip('Equalizer').first);
      await tester.pump();
      expect(fixture.eqVisible, isFalse);
      expect(find.byType(ClassicEqualizerPanel), findsNothing);
      expect(find.byType(ClassicPlaylistPanel), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('rotation keeps callbacks and maximizes original player safely',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    tester.view.physicalSize = const Size(800, 360);
    await tester.pump();
    final surface = find.byKey(const Key('mobile-player-surface'));
    final size = tester.getSize(surface);
    expect(size.width / size.height, closeTo(275 / 116, .001));
    expect(size.height, closeTo(272, .001)); // 360 - safe 40 - nav 48
    expect(find.byType(ClassicEqualizerPanel), findsOneWidget);
    expect(find.byTooltip('Equalizer'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(fixture.plays, 1);
    expect(fixture.pauses, 1);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pump();
    expect(find.byType(ClassicEqualizerPanel), findsOneWidget);
    expect(fixture.plays, 1);
    expect(fixture.pauses, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in const [Size(640, 360), Size(960, 430), Size(320, 180)]) {
    testWidgets('$size landscape shows either original player or visualization',
        (tester) async {
      await viewport(tester, size);
      final fixture = PhoneFixture()
        ..volume = .63
        ..seek = const Duration(seconds: 71);
      addTearDown(fixture.dispose);
      await tester.pumpWidget(fixture.host(fontScale: 2));
      await tester.pump();
      expect(find.byType(ClassicMainPanel), findsOneWidget);
      expect(find.byKey(const Key('fixture-visualization')), findsNothing);
      expectEntirePanel(tester, find.byType(ClassicMainPanel),
          find.byKey(const Key('mobile-player-surface')));
      await tester.tap(find.byKey(const Key('mobile-visualization-view')));
      await tester.pump();
      expect(find.byType(ClassicMainPanel), findsNothing);
      expect(find.byType(ClassicEqualizerPanel), findsNothing);
      expect(find.byType(ClassicPlaylistPanel), findsNothing);
      final surface =
          find.byKey(const Key('mobile-landscape-visualization-surface'));
      expect(find.byKey(const Key('fixture-visualization')), findsOneWidget);
      expect(
          tester.getRect(surface),
          Rect.fromLTRB(
              12,
              tester.getBottomLeft(find.byKey(const Key('mobile-more'))).dy,
              size.width - 8,
              size.height - 16));
      await navigationAction(tester, 'mobile-visualization-settings');
      await tester.pump();
      expect(fixture.settingsOpened, 1);
      expect(fixture.visibility.last, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(ClassicMainPanel), findsOneWidget);
      expect(find.byKey(const Key('fixture-visualization')), findsNothing);
      expect(fixture.visibility.last, isFalse);
      expect(fixture.visualizationStarts, 1);
      expect(fixture.volume, .63);
      expect(fixture.seek, const Duration(seconds: 71));
      expect(fixture.plays, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'portrait visualization rotation defaults to whole landscape player',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-visualization-view')));
    await tester.pump();
    expect(find.byType(ClassicMainPanel), findsOneWidget);
    expect(find.byKey(const Key('fixture-visualization')), findsOneWidget);
    tester.view.physicalSize = const Size(800, 360);
    await tester.pump();
    await tester.pump();
    expect(find.byType(ClassicMainPanel), findsOneWidget);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(fixture.visibility.last, isFalse);
    await tester.tap(find.byKey(const Key('mobile-visualization-view')));
    await tester.pump();
    expect(find.byType(ClassicMainPanel), findsNothing);
    expect(find.byKey(const Key('fixture-visualization')), findsOneWidget);
    await tester.tap(find.byKey(const Key('mobile-player-view')));
    await tester.pump();
    expect(find.byType(ClassicMainPanel), findsOneWidget);
    expect(fixture.visibility.last, isFalse);
    expect(fixture.plays, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final cover in ['menu']) {
    testWidgets('rotation under $cover returns to the whole landscape player',
        (tester) async {
      await viewport(tester, const Size(360, 800));
      final fixture = PhoneFixture();
      addTearDown(fixture.dispose);
      await tester.pumpWidget(fixture.host());
      await tester.pump();
      fixture.menuCallback = () =>
          Navigator.of(tester.element(find.byType(MobileSkinComposition)))
              .push<void>(MaterialPageRoute(
                  builder: (_) => const Scaffold(body: Text('Menu fixture'))));
      await tester.tap(find.byKey(const Key('mobile-visualization-view')));
      await tester.pump();
      await tester.tap(find.byTooltip('Player menu'));
      await routeFrame(tester);
      tester.view.physicalSize = const Size(800, 360);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await routeFrame(tester);
      expect(find.byType(ClassicMainPanel), findsOneWidget);
      expect(find.byKey(const Key('fixture-visualization')), findsNothing);
      expect(fixture.visibility.last, isFalse);
      expect(fixture.visualizationStarts, 1);
      expect(fixture.plays, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final useBack in [true, false]) {
    testWidgets(
        'pending landscape retry can be cancelled with ${useBack ? 'Back' : 'Player'}',
        (tester) async {
      await viewport(tester, const Size(800, 360));
      final fixture = PhoneFixture()..seek = const Duration(seconds: 71);
      addTearDown(fixture.dispose);
      await tester.pumpWidget(fixture.host());
      await tester.pump();
      await tester.tap(find.byKey(const Key('mobile-visualization-view')));
      await tester.pump();
      final opened = Completer<void>();
      fixture.update(() => fixture.visualizationReady = false);
      fixture.openVisualizationCallback = () => opened.future;
      await tester.pump();
      await tester.tap(find.byKey(const Key('mobile-visualization-view')));
      await tester.pump();
      if (useBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byKey(const Key('mobile-player-view')));
      }
      await tester.pump();
      expect(find.byType(ClassicMainPanel), findsOneWidget);
      expect(find.byKey(const Key('fixture-visualization')), findsNothing);
      expect(fixture.visibility.last, isFalse);
      opened.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byType(ClassicMainPanel), findsOneWidget);
      expect(find.byKey(const Key('fixture-visualization')), findsNothing);
      expect(fixture.visibility.last, isFalse);
      expect(fixture.visualizationStarts, 2);
      expect(fixture.seek, const Duration(seconds: 71));
      expect(fixture.plays, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('rotation cancels pending portrait visualization selection',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final opened = Completer<void>();
    final fixture = PhoneFixture()
      ..openVisualizationCallback = (() => opened.future);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-visualization-view')));
    await tester.pump();
    tester.view.physicalSize = const Size(800, 360);
    await tester.pump();
    opened.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(ClassicMainPanel), findsOneWidget);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(fixture.visibility, [false]);
    expect(fixture.visualizationStarts, 1);
    expect(fixture.plays, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'large text with constrained height keeps whole fullscreen player',
      (tester) async {
    await viewport(tester, const Size(320, 280));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host(fontScale: 2));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await navigationAction(tester, 'mobile-focus-player');
    await routeFrame(tester);
    expect(find.byType(MobileFullscreenPlayerPage), findsOneWidget);
    expectEntirePanel(tester, find.byType(ClassicMainPanel),
        find.byKey(const Key('mobile-fullscreen-player-viewport')));
    expect(tester.takeException(), isNull);
    expect(
        find.byKey(const Key('mobile-fullscreen-player-back')), findsNothing);
    await tester.binding.handlePopRoute();
    await routeFrame(tester);
    expect(find.byType(MobileFullscreenPlayerPage), findsNothing);
    expect(fixture.visibility, [false, false]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'fullscreen player keeps all original transport and sliders visible',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await navigationAction(tester, 'mobile-focus-player');
    await routeFrame(tester);
    final panel = find.byType(ClassicMainPanel).last;
    final playerViewport =
        find.byKey(const Key('mobile-fullscreen-player-viewport'));
    expectEntirePanel(tester, panel, playerViewport);
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.byType(ClassicEqualizerPanel), findsNothing);
    expect(find.byType(ClassicPlaylistPanel), findsNothing);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(
        find.byKey(const Key('mobile-fullscreen-player-back')), findsNothing);
    expect(find.byTooltip('Return to player'), findsNothing);
    expect(
        tester.getRect(playerViewport), const Rect.fromLTRB(12, 24, 352, 784));
    final playPoint = skinPoint(tester, panel, const Offset(50, 97));
    await tester.tapAt(playPoint);
    await tester.pump();
    expect(fixture.plays, 1);
    await tester.tapAt(skinPoint(tester, panel, const Offset(163, 63)));
    await tester.pump();
    expect(fixture.volume, greaterThan(.8));
    await tester.binding.handlePopRoute();
    await routeFrame(tester);
    expect(fixture.volume, greaterThan(.8));
    expect(fixture.plays, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'fullscreen main fits actual safe bounds and restores policy and visualization',
      (tester) async {
    final platformCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      return null;
    });
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture()
      ..volume = .63
      ..seek = const Duration(seconds: 71);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-visualization-view')));
    await tester.pump();
    expect(fixture.visibility.last, isTrue);
    await navigationAction(tester, 'mobile-focus-player');
    await routeFrame(tester);
    final page = tester.widget<MobileFullscreenPlayerPage>(
        find.byType(MobileFullscreenPlayerPage));
    expect(page.animation, same(fixture));
    expect(page.panelBuilder, fixture.player);
    expect(fixture.visualizationStarts, 1);
    expect(fixture.visibility.last, isFalse);
    expect(
        fixture.fullscreen, isEmpty); // Main has no renderer fullscreen action.
    expect(
        platformCalls
            .where((call) =>
                call.method == 'SystemChrome.setPreferredOrientations')
            .single
            .arguments,
        [
          'DeviceOrientation.landscapeLeft',
          'DeviceOrientation.landscapeRight'
        ]);

    // The OS can ignore the request. Fit portrait, honored landscape, and a
    // very short multi-window safe area using their actual dimensions.
    final panel = find.byType(ClassicMainPanel);
    final playerViewport =
        find.byKey(const Key('mobile-fullscreen-player-viewport'));
    for (final size in [
      const Size(360, 800),
      const Size(800, 360),
      const Size(800, 80)
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(tester.getSize(panel), const Size(275, 116));
      expectEntirePanel(tester, panel, playerViewport);
      final returnButton =
          find.byKey(const Key('mobile-fullscreen-player-back'));
      expect(returnButton, findsNothing);
      expect(tester.getRect(playerViewport),
          Rect.fromLTRB(12, 24, size.width - 8, size.height - 16));
      expect(tester.takeException(), isNull);
    }
    await tester.binding.handlePopRoute();
    tester.view.physicalSize = const Size(360, 800);
    await routeFrame(tester);
    expect(find.byType(MobileFullscreenPlayerPage), findsNothing);
    expect(find.byKey(const Key('fixture-visualization')), findsOneWidget);
    expect(fixture.visibility.last, isTrue);
    expect(fixture.visualizationStarts, 1);
    expect(fixture.volume, .63);
    expect(fixture.seek, const Duration(seconds: 71));
    expect(
        platformCalls
            .where((call) =>
                call.method == 'SystemChrome.setPreferredOrientations')
            .last
            .arguments,
        isEmpty);
    expect(
        platformCalls
            .where(
                (call) => call.method == 'SystemChrome.setEnabledSystemUIMode')
            .map((call) => call.arguments),
        ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in const [Size(320, 800), Size(430, 800), Size(800, 360)]) {
    testWidgets(
        '$size toolbar keeps all nine actions in one row and toggles panels',
        (tester) async {
      await viewport(tester, size);
      final fixture = PhoneFixture()
        ..eqVisible = false
        ..playlistVisible = false;
      addTearDown(fixture.dispose);
      await tester.pumpWidget(fixture.host(fontScale: 2));
      await tester.pump();
      final screen = Rect.fromLTWH(12, 24, size.width - 20, size.height - 40);
      Rect? previousButton;
      for (final key in [
        'mobile-player-view',
        'mobile-focus-player',
        'mobile-focus-playlist',
        'mobile-focus-equalizer',
        'mobile-visualization-view',
        'mobile-visualization-fullscreen',
        'mobile-karaoke-view',
        'mobile-karaoke-fullscreen',
        'mobile-more',
      ]) {
        final button = find.byKey(Key(key));
        expect(button, findsOneWidget);
        expect(screen.contains(tester.getRect(button).topLeft), isTrue);
        expect(
            screen.inflate(.001).contains(tester.getRect(button).bottomRight),
            isTrue);
        final bounds = tester.getRect(button);
        expect(bounds.height, 48);
        expect(bounds.width, greaterThanOrEqualTo(30));
        expect(bounds.center.dy, closeTo(screen.top + 24, .001),
            reason: 'Every action must stay in the same row.');
        if (previousButton != null) {
          expect(
              bounds.left, greaterThanOrEqualTo(previousButton.right - .001));
        }
        previousButton = bounds;
        expect(button.hitTestable(), findsOneWidget);
      }
      for (final kind in ['equalizer', 'playlist']) {
        final panel = kind == 'equalizer'
            ? find.byType(ClassicEqualizerPanel)
            : find.byType(ClassicPlaylistPanel);
        Future<void> toggle() async {
          if (kind == 'equalizer') {
            await navigationAction(tester, 'mobile-focus-equalizer');
          } else {
            await tester.tap(find.byKey(const Key('mobile-focus-playlist')));
            await tester.pump();
          }
        }

        await toggle();
        expect(panel, findsOneWidget);
        final main =
            tester.widget<ClassicMainPanel>(find.byType(ClassicMainPanel));
        expect(kind == 'equalizer' ? main.eqVisible : main.playlistVisible,
            isTrue);
        await toggle();
        expect(panel, findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('visualization and original skin buttons share panel state',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    final pl = find.byKey(const Key('mobile-focus-playlist'));
    final viz = find.byKey(const Key('mobile-visualization-view'));
    await tester.tap(viz);
    await tester.pump();
    expect(fixture.eqVisible, isFalse);
    expect(fixture.playlistVisible, isFalse);
    var main = tester.widget<ClassicMainPanel>(find.byType(ClassicMainPanel));
    expect(main.eqVisible, isFalse);
    expect(main.playlistVisible, isFalse);
    expect(tester.widget<IconButton>(pl).color, Colors.grey);
    await navigationAction(tester, 'mobile-focus-equalizer');
    await tester.pump();
    expect(find.byType(ClassicEqualizerPanel), findsOneWidget);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(fixture.visibility.last, isFalse);
    await tester.tap(viz);
    await tester.pump();
    // Exercise the real small original skin button while viz covers the panels.
    await tester.tap(find.byTooltip('Playlist').first);
    await tester.pump();
    await tester.pump();
    expect(fixture.playlistVisible, isTrue);
    expect(find.byType(ClassicPlaylistPanel), findsOneWidget);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(fixture.visibility.last, isFalse);
    expect(tester.widget<IconButton>(pl).color, Colors.white);
    await tester.tap(viz);
    await tester.pump();
    await tester.tap(find.byTooltip('Equalizer').first);
    await tester.pump();
    await tester.pump();
    expect(find.byType(ClassicEqualizerPanel), findsOneWidget);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    await tester.tap(viz);
    await tester.pump();
    await tester.tap(viz);
    await tester.pump();
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(fixture.eqVisible, isFalse);
    expect(fixture.playlistVisible, isFalse);
    expect(fixture.plays, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('panel selection cancels a pending visualization start',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final opened = Completer<void>();
    final fixture = PhoneFixture()
      ..eqVisible = false
      ..playlistVisible = false
      ..openVisualizationCallback = (() => opened.future);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-visualization-view')));
    await tester.pump();
    await tester.tap(find.byTooltip('Equalizer').first);
    await tester.pump();
    opened.complete();
    await tester.pump();
    await tester.pump();
    expect(fixture.eqVisible, isTrue);
    expect(find.byType(ClassicEqualizerPanel), findsOneWidget);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(fixture.visibility.last, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('later visualization selection cancels a delayed panel toggle',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    final viz = find.byKey(const Key('mobile-visualization-view'));
    await tester.tap(viz);
    await tester.pump();
    final suspended = Completer<void>();
    fixture.visibilityCallback = (visible) async {
      if (!visible) await suspended.future;
    };
    await navigationAction(tester, 'mobile-focus-equalizer');
    await tester.pump();
    await tester.tap(viz);
    await tester.pump();
    suspended.complete();
    await tester.pump();
    await tester.pump();
    expect(fixture.eqVisible, isFalse);
    expect(find.byKey(const Key('fixture-visualization')), findsOneWidget);
    expect(fixture.visibility.last, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in const [Size(320, 180), Size(360, 800)]) {
    for (final error in [true, false]) {
      testWidgets(
          '$size single-row toolbar fits with ${error ? 'error' : 'transition'} notice',
          (tester) async {
        await viewport(tester, size);
        final fixture = PhoneFixture()
          ..error = error ? 'Error fixture' : null
          ..transitionNotice = error ? null : 'Transition fixture';
        addTearDown(fixture.dispose);
        await tester.pumpWidget(fixture.host(fontScale: 2));
        await tester.pump();
        expect(find.byKey(const Key('mobile-player-view')).hitTestable(),
            findsOneWidget);
        expect(
            find.byKey(const Key('mobile-more')).hitTestable(), findsOneWidget);
        expect(find.byType(ClassicMainPanel), findsOneWidget);
        final dismiss = find
            .byTooltip(error ? 'Dismiss error' : 'Dismiss transition notice');
        expect(dismiss, size.height > 180 ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('fullscreen visualization starts from the panel view',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await navigationAction(tester, 'mobile-visualization-fullscreen');
    await routeFrame(tester);
    expect(fixture.eqVisible, isFalse);
    expect(fixture.playlistVisible, isFalse);
    expect(fixture.fullscreen, [true]);
    expect(find.byKey(const Key('mobile-fullscreen-visualization-surface')),
        findsOneWidget);
    await tester.binding.handlePopRoute();
    await routeFrame(tester);
    expect(fixture.fullscreen, [true, false]);
    expect(find.byKey(const Key('fixture-visualization')), findsOneWidget);
    expect(fixture.visibility.last, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final visualizationFullscreen in [false, true]) {
    testWidgets(
        '${visualizationFullscreen ? 'visualization' : 'main'} fullscreen ignores concurrent routes during delayed orientation',
        (tester) async {
      final orientationEntered = Completer<void>();
      final platformCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        if (call.method == 'SystemChrome.setPreferredOrientations' &&
            (call.arguments as List).isNotEmpty) {
          await orientationEntered.future;
        }
        return null;
      });
      await viewport(tester, const Size(360, 800));
      final fixture = PhoneFixture()
        ..eqVisible = false
        ..playlistVisible = false
        ..volume = .63
        ..seek = const Duration(seconds: 71);
      addTearDown(fixture.dispose);
      await tester.pumpWidget(fixture.host());
      await tester.pump();
      await tester.tap(find.byKey(const Key('mobile-visualization-view')));
      await tester.pump();
      await navigationAction(
          tester,
          visualizationFullscreen
              ? 'mobile-visualization-fullscreen'
              : 'mobile-focus-player');
      await tester.pump();
      await navigationAction(
          tester,
          visualizationFullscreen
              ? 'mobile-visualization-fullscreen'
              : 'mobile-focus-player');
      await navigationAction(
          tester,
          visualizationFullscreen
              ? 'mobile-focus-player'
              : 'mobile-visualization-fullscreen');
      final dynamic menuAction = tester
          .widget<MobileSkinComposition>(find.byType(MobileSkinComposition))
          .onOpenMenu;
      // The original main control is guarded by MainWindowPage, covered by the separate real-session test.
      expect(menuAction, isNotNull);
      await tester.pump();
      expect(
          platformCalls.where(
              (call) => call.method == 'SystemChrome.setPreferredOrientations'),
          hasLength(1));
      expect(fixture.menusOpened, 0);
      expect(fixture.fullscreen, visualizationFullscreen ? [true] : isEmpty);
      orientationEntered.complete();
      await routeFrame(tester);
      expect(find.byTooltip('Return to player', skipOffstage: false),
          findsNothing);
      expect(find.byType(MobileFullscreenPlayerPage, skipOffstage: false),
          visualizationFullscreen ? findsNothing : findsOneWidget);
      await tester.binding.handlePopRoute();
      await routeFrame(tester);
      expect(find.byTooltip('Return to player', skipOffstage: false),
          findsNothing);
      expect(
          platformCalls
              .where((call) =>
                  call.method == 'SystemChrome.setPreferredOrientations')
              .map((call) => call.arguments),
          [
            [
              'DeviceOrientation.landscapeLeft',
              'DeviceOrientation.landscapeRight'
            ],
            <String>[]
          ]);
      expect(
          platformCalls
              .where((call) =>
                  call.method == 'SystemChrome.setEnabledSystemUIMode')
              .map((call) => call.arguments),
          ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge']);
      expect(fixture.visibility.last, isTrue);
      expect(fixture.visualizationStarts, 1);
      expect(fixture.volume, .63);
      expect(fixture.seek, const Duration(seconds: 71));
      expect(fixture.fullscreen,
          visualizationFullscreen ? [true, false] : isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final source in [false, true]) {
    testWidgets(
        'original skin ${source ? 'source' : 'menu'} shares fullscreen transition guard and opens child routes',
        (tester) async {
      final entered = Completer<void>();
      final restored = Completer<void>();
      var restoreRequested = false;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          if ((call.arguments as List).isNotEmpty) {
            await entered.future;
          } else {
            restoreRequested = true;
            await restored.future;
          }
        }
        return null;
      });
      await viewport(tester, const Size(360, 800));
      final session = MobileNavigationSession();
      addTearDown(session.dispose);
      await tester
          .pumpWidget(MaterialApp(home: MainWindowPage(session: session)));
      await tester.pump();
      final point = source ? const Offset(147, 97) : const Offset(10, 7);
      await navigationAction(tester, 'mobile-focus-player');
      await tester.pump();
      await tester
          .tapAt(skinPoint(tester, find.byType(ClassicMainPanel), point));
      await tester.pump();
      expect(find.byType(MobilePlayerMenu), findsNothing);
      expect(find.byType(CrossAmpSimpleDialog), findsNothing);

      entered.complete();
      await routeFrame(tester);
      expect(find.byType(MobileFullscreenPlayerPage), findsOneWidget);
      await tester
          .tapAt(skinPoint(tester, find.byType(ClassicMainPanel).last, point));
      await routeFrame(tester);
      if (source) {
        expect(find.byType(CrossAmpSimpleDialog), findsOneWidget);
      } else {
        expect(find.byType(MobilePlayerMenu), findsOneWidget);
        // A selected async command must retain the shared lease when the menu
        // hands off to a dialog after its reverse transition has completed.
        await tester.tap(find.text('Open media from menu'));
        await routeFrame(tester);
        await routeFrame(tester);
        expect(find.byType(MobilePlayerMenu), findsNothing);
        expect(find.byType(CrossAmpSimpleDialog), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await routeFrame(tester);
      expect(find.byType(MobileFullscreenPlayerPage), findsOneWidget);
      expect(find.byType(CrossAmpSimpleDialog), findsNothing);

      if (!source) {
        await tester.tapAt(skinPoint(
            tester, find.byType(ClassicMainPanel).last, const Offset(10, 7)));
        await routeFrame(tester);
        expect(find.text('Phone proof details'), findsNothing);
        await tester.tap(find.text('About CrossAmp · licenses & privacy'));
        await routeFrame(tester);
        await routeFrame(tester);
        expect(find.byType(CrossAmpAboutPage), findsOneWidget);
        await tester.binding.handlePopRoute();
        await routeFrame(tester);
        expect(find.byType(MobileFullscreenPlayerPage), findsOneWidget);
      }

      await tester.binding.handlePopRoute();
      await routeFrame(tester);
      expect(restoreRequested, isTrue);
      expect(find.byType(MobileFullscreenPlayerPage), findsNothing);
      await tester
          .tapAt(skinPoint(tester, find.byType(ClassicMainPanel), point));
      await tester.pump();
      expect(find.byType(MobilePlayerMenu), findsNothing);
      expect(find.byType(CrossAmpSimpleDialog), findsNothing);
      restored.complete();
      await routeFrame(tester);
      await tester
          .tapAt(skinPoint(tester, find.byType(ClassicMainPanel), point));
      await routeFrame(tester);
      expect(
          source
              ? find.byType(CrossAmpSimpleDialog)
              : find.byType(MobilePlayerMenu),
          findsOneWidget);
      await tester.binding.handlePopRoute();
      await routeFrame(tester);
      expect(session.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'failed visualization suspension releases the covered route guard',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    var failSuspend = true;
    final fixture = PhoneFixture()
      ..visibilityCallback = (visible) async {
        if (!visible && failSuspend) {
          failSuspend = false;
          throw StateError('Suspension failed');
        }
      };
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    // Await the actual button callback so its asynchronous error is observed.
    final dynamic action = tester
        .widget<IconButton>(find.byKey(const Key('mobile-focus-player')))
        .onPressed;
    await expectLater(action(), throwsStateError);
    expect(find.byType(MobileFullscreenPlayerPage), findsNothing);
    await navigationAction(tester, 'mobile-focus-player');
    await routeFrame(tester);
    expect(find.byType(MobileFullscreenPlayerPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await routeFrame(tester);
    expect(find.byType(MobileFullscreenPlayerPage), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('visualization routes preserve session and suspend when hidden',
      (tester) async {
    // A widget test has no Android embedder to acknowledge orientation calls.
    // Complete that platform boundary explicitly and verify its policy below.
    final platformCalls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture()..eqVisible = false;
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-visualization-view')));
    await tester.pump();
    expect(fixture.visualizationStarts, 1);
    expect(fixture.visibility.last, isTrue);
    expect(find.byKey(const Key('fixture-visualization')), findsOneWidget);
    expect(find.byType(ClassicMainPanel), findsOneWidget);
    final fullscreen = find.byKey(const Key('mobile-visualization-fullscreen'));
    expect(tester.widget<IconButton>(fullscreen).onPressed, isNotNull);
    await tester.tap(fullscreen);
    await routeFrame(tester);
    expect(fixture.fullscreen, [true]);
    expect(
        platformCalls
            .where((call) =>
                call.method == 'SystemChrome.setPreferredOrientations')
            .single
            .arguments,
        [
          'DeviceOrientation.landscapeLeft',
          'DeviceOrientation.landscapeRight'
        ]);
    expect(find.byTooltip('Return to player'), findsNothing);
    final surface =
        find.byKey(const Key('mobile-fullscreen-visualization-surface'));
    // No app controls cover the preset. Fill the actual safe body even when
    // the OS ignores the requested landscape orientation.
    expect(tester.getRect(surface), const Rect.fromLTRB(12, 24, 352, 784));
    expect(find.descendant(of: surface, matching: find.byType(IconButton)),
        findsNothing);
    await tester.binding.handlePopRoute();
    await routeFrame(tester);
    expect(fixture.fullscreen, [true, false]);
    expect(
        platformCalls
            .where((call) =>
                call.method == 'SystemChrome.setPreferredOrientations')
            .last
            .arguments,
        isEmpty);
    expect(
        platformCalls
            .where(
                (call) => call.method == 'SystemChrome.setEnabledSystemUIMode')
            .map((call) => call.arguments),
        ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge']);
    expect(find.byTooltip('Return to player'), findsNothing);
    expect(fixture.visibility.last, isTrue);
    await tester.tap(find.byKey(const Key('mobile-player-view')));
    await tester.pump();
    expect(fixture.visibility.last, isFalse);
    expect(find.byKey(const Key('fixture-visualization')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shaded fullscreen expands the whole panel and retains callbacks',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture()..shaded = true;
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await navigationAction(tester, 'mobile-focus-player');
    await routeFrame(tester);
    final panel = find.byType(ClassicMainPanel).last;
    expect(tester.getSize(panel), const Size(275, 14));
    final playerViewport =
        find.byKey(const Key('mobile-fullscreen-player-viewport'));
    expectEntirePanel(tester, panel, playerViewport);
    await tester.tapAt(skinPoint(tester, panel, const Offset(258, 7)));
    await tester.pump();
    await tester.pump();
    expect(fixture.shaded, isFalse);
    expect(tester.getSize(panel), const Size(275, 116));
    expectEntirePanel(tester, panel, playerViewport);
    await tester.tapAt(skinPoint(tester, panel, const Offset(50, 97)));
    await tester.pump();
    expect(fixture.plays, 1);
    await tester.tapAt(skinPoint(tester, panel, const Offset(163, 63)));
    await tester.pump();
    expect(fixture.volume, greaterThan(.8));
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await routeFrame(tester);
    expect(fixture.plays, 1);
    expect(fixture.volume, greaterThan(.8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unready visualization cannot request fullscreen',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture()
      ..eqVisible = false
      ..visualizationReady = false;
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-visualization-view')));
    await tester.pump();
    final fullscreen = tester.widget<IconButton>(
        find.byKey(const Key('mobile-visualization-fullscreen')));
    expect(fullscreen.onPressed, isNull);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'selected unready visualization can retry without toggling closed',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final session = RetryVisualizationSession();
    addTearDown(session.dispose);
    await tester
        .pumpWidget(MaterialApp(home: MainWindowPage(session: session)));
    await tester.pump();
    final view = find.byKey(const Key('mobile-visualization-view'));
    await tester.tap(view);
    await tester.pump();
    expect(session.actions, ['open']);
    expect(session.commands, isEmpty);
    expect(find.text('Retry fixture'), findsOneWidget);
    await tester.tap(view);
    await tester.pump();
    expect(session.actions, ['open', 'open']);
    expect(session.commands, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mobile menu submenus back and selected command use same tree',
      (tester) async {
    await viewport(tester, const Size(320, 500));
    final item = menus.MenuItem.checkbox(label: 'Repeat', checked: true);
    menus.MenuItem? selected;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async {
                      selected = await Navigator.of(context)
                          .push<menus.MenuItem>(MaterialPageRoute(
                              builder: (_) => MobilePlayerMenu(
                                      menu: menus.Menu(items: [
                                    menus.MenuItem.submenu(
                                        label: 'Playback',
                                        submenu: menus.Menu(items: [item])),
                                    menus.MenuItem(
                                        label: 'Disabled', disabled: true),
                                  ]))));
                    },
                    child: const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await routeFrame(tester);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    await tester.tap(find.text('Playback'));
    await tester.pump();
    expect(find.text('Repeat'), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Disabled'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await routeFrame(tester);
    expect(find.byType(MobilePlayerMenu), findsNothing);
    expect(selected, isNull);
    await tester.tap(find.text('Open'));
    await routeFrame(tester);
    await tester.tap(find.text('Playback'));
    await tester.pump();
    await tester.tap(find.text('Repeat'));
    await routeFrame(tester);
    expect(selected, same(item));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mobile addition modes remain reachable at large font scale',
      (tester) async {
    await viewport(tester, const Size(320, 640));
    SourceAddMode? selected;
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async {
                      selected = await showDialog<SourceAddMode>(
                          context: context,
                          builder: (_) =>
                              const SourceAddModeDialog(mobile: true));
                    },
                    child: const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await routeFrame(tester);
    final last = find.text(SourceAddMode.values.last.label);
    await tester.ensureVisible(last);
    await tester.pump();
    await tester.tap(last);
    await routeFrame(tester);
    expect(selected, SourceAddMode.values.last);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mobile stream dialog keeps type and submit usable at font2',
      (tester) async {
    await viewport(tester, const Size(320, 640));
    MediaSource? selected;
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async {
                      selected = await showDialog<MediaSource>(
                          context: context,
                          builder: (_) => const AddStreamDialog(mobile: true));
                    },
                    child: const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await routeFrame(tester);
    await tester.enterText(find.byType(TextField), 'https://example.test/song');
    // Let EditableText's caret reveal finish before scrolling to another row.
    await tester.pumpAndSettle();
    final http = find.text('HTTP media file');
    await tester.ensureVisible(http);
    await tester.pumpAndSettle();
    await tester.tap(http);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add stream'));
    await routeFrame(tester);
    expect(selected?.kind, SourceKind.httpMedia);
    expect(selected?.locator, 'https://example.test/song');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
