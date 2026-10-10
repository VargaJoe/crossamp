import 'package:contextual_menu/contextual_menu.dart' as menus;
import 'package:cross_amp/ui/mobile/mobile_player_menu.dart';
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
  int plays = 0, pauses = 0, stops = 0, sources = 0, menusOpened = 0;
  int visualizationStarts = 0, settingsOpened = 0;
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
      onOpenMenu: () => menusOpened++,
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
              onOpenMenu: () async => menusOpened++,
              onOpenVisualization: () async => visualizationStarts++,
              onVisualizationSettings: () async => settingsOpened++,
              onVisualizationFullscreen: (value) async => fullscreen.add(value),
              onVisualizationVisibility: (value) async =>
                  visibility.add(value))));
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

Future<void> viewport(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> routeFrame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Offset skinPoint(WidgetTester tester, Finder panel, Offset point) =>
    (tester.renderObject(panel) as RenderBox).localToGlobal(point);

void main() {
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
    expect(find.byType(ClassicEqualizerPanel), findsNothing);
    expect(find.byKey(const Key('mobile-focus-equalizer')), findsOneWidget);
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

  testWidgets('large text with constrained height keeps navigation and focus',
      (tester) async {
    await viewport(tester, const Size(320, 280));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host(fontScale: 2));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('mobile-focus-player')));
    await routeFrame(tester);
    expect(find.byType(MobileSkinFocusPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await routeFrame(tester);
    expect(find.byType(MobileSkinFocusPage), findsNothing);
    expect(fixture.visibility, [false, false]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('focus uses original transport and pan reaches distant controls',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-focus-player')));
    await routeFrame(tester);
    final panel = find.byType(ClassicMainPanel).last;
    final zoom = tester.widget<InteractiveViewer>(
        find.byKey(const Key('mobile-focus-viewport')));
    expect(zoom.transformationController!.value.getMaxScaleOnAxis(), 6);
    final playPoint = skinPoint(tester, panel, const Offset(50, 97));
    await tester.tapAt(playPoint);
    await tester.pump();
    expect(fixture.plays, 1);
    final before = zoom.transformationController!.value.clone();
    await tester.tap(find.byKey(const Key('mobile-focus-pan')));
    await tester.pump();
    await tester.drag(find.byKey(const Key('mobile-focus-viewport')),
        const Offset(-460, 210));
    await tester.pump();
    expect(zoom.transformationController!.value, isNot(before));
    await tester.tap(find.byKey(const Key('mobile-focus-pan')));
    await tester.pump();
    // Center the original volume slider using the same transform controller
    // after a real pan, then interact with its visible original bounds.
    final viewportBox =
        tester.getSize(find.byKey(const Key('mobile-focus-viewport')));
    zoom.transformationController!.value = Matrix4.identity()
      ..translate(
          viewportBox.width / 2 - 160 * 6, viewportBox.height / 2 - 63 * 6)
      ..scale(6.0);
    await tester.pump();
    await tester.tapAt(skinPoint(tester, panel, const Offset(163, 63)));
    await tester.pump();
    expect(fixture.volume, greaterThan(.8));
    await tester.pageBack();
    await routeFrame(tester);
    expect(fixture.volume, greaterThan(.8));
    expect(fixture.plays, 1);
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
    expect(find.byTooltip('Return to player'), findsOneWidget);
    await tester.tap(find.byTooltip('Return to player'));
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

  testWidgets('shaded focus expands without clipping transport or sliders',
      (tester) async {
    await viewport(tester, const Size(360, 800));
    final fixture = PhoneFixture()..shaded = true;
    addTearDown(fixture.dispose);
    await tester.pumpWidget(fixture.host());
    await tester.pump();
    await tester.tap(find.byKey(const Key('mobile-focus-player')));
    await routeFrame(tester);
    final panel = find.byType(ClassicMainPanel).last;
    expect(tester.getSize(panel), const Size(275, 14));
    final viewer = tester.widget<InteractiveViewer>(
        find.byKey(const Key('mobile-focus-viewport')));
    final size = tester.getSize(find.byKey(const Key('mobile-focus-viewport')));
    viewer.transformationController!.value = Matrix4.identity()
      ..translate(size.width / 2 - 258 * 6, size.height / 2 - 7 * 6)
      ..scale(6.0);
    await tester.pump();
    await tester.tapAt(skinPoint(tester, panel, const Offset(258, 7)));
    await tester.pump();
    await tester.pump();
    expect(fixture.shaded, isFalse);
    expect(tester.getSize(panel), const Size(275, 116));
    await tester.tapAt(skinPoint(tester, panel, const Offset(50, 97)));
    await tester.pump();
    expect(fixture.plays, 1);
    viewer.transformationController!.value = Matrix4.identity()
      ..translate(size.width / 2 - 160 * 6, size.height / 2 - 63 * 6)
      ..scale(6.0);
    await tester.pump();
    await tester.tapAt(skinPoint(tester, panel, const Offset(163, 63)));
    await tester.pump();
    expect(fixture.volume, greaterThan(.8));
    expect(tester.takeException(), isNull);
    await tester.pageBack();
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
    await tester.tap(find.text('Playback'));
    await tester.pump();
    expect(find.text('Repeat'), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Disabled'), findsOneWidget);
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
    await tester.tap(find.text('Add stream'));
    await routeFrame(tester);
    expect(selected?.kind, SourceKind.httpMedia);
    expect(selected?.locator, 'https://example.test/song');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
