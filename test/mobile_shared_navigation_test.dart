import 'package:cross_amp/main.dart';
import 'package:cross_amp/ui/about_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/mobile/mobile_navigation_shell.dart';
import 'package:cross_amp/ui/mobile/mobile_player_menu.dart';
import 'package:cross_amp/ui/mobile/mobile_skin_composition.dart';
import 'package:cross_amp/ui/mobile/mobile_skin_focus.dart';
import 'package:cross_amp/ui/skin/skin_panels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mobile_navigation_session.dart';

const _toolbarKeys = [
  'mobile-player-view',
  'mobile-focus-player',
  'mobile-focus-playlist',
  'mobile-focus-equalizer',
  'mobile-visualization-view',
  'mobile-visualization-fullscreen',
  'mobile-karaoke-view',
  'mobile-karaoke-fullscreen',
  'mobile-more',
];

const _pages = [
  ('mobile-visualization-settings', 'Visualization settings'),
  ('mobile-karaoke-settings', 'Karaoke'),
  ('mobile-system-controls', 'System controls'),
  ('mobile-device-link', 'Device link'),
  ('mobile-transition-settings', 'Transition between tracks'),
  ('mobile-skin-settings', 'Skins'),
  ('mobile-system-logs', 'System logs'),
  ('mobile-about', 'About CrossAmp'),
];

Future<void> _frame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<MobileNavigationSession> _host(WidgetTester tester,
    {bool panelsVisible = false, double textScale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 720);
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final session = MobileNavigationSession(panelsVisible: panelsVisible);
  addTearDown(session.dispose);
  await tester.pumpWidget(CrossAmpApp(session: session));
  await _frame(tester);
  await _frame(tester);
  return session;
}

Future<void> _finish(
    WidgetTester tester, MobileNavigationSession session) async {
  await tester.pumpWidget(const SizedBox());
  // Idle DeviceLink owns a periodic expiry timer. Dispose the session before
  // the widget binding checks for pending fake timers, rather than in teardown.
  session.dispose();
}

Future<void> _openMore(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('mobile-more')));
  await _frame(tester);
}

Future<void> _openPage(WidgetTester tester, String key) async {
  await _openMore(tester);
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await _frame(tester);
  await _frame(tester);
}

Future<void> _home(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('mobile-player-view')));
  await _frame(tester);
  await _frame(tester);
  expect(find.byType(CrossAmpPage, skipOffstage: false), findsNothing);
  expect(Navigator.of(tester.element(find.byType(MainWindowPage))).canPop(),
      isFalse);
}

void _expectBar(WidgetTester tester,
    {required bool onPage, bool homeSelected = true}) {
  Rect? previous;
  for (final key in _toolbarKeys) {
    final button = find.byKey(Key(key));
    expect(button, findsOneWidget, reason: key);
    expect(button.hitTestable(), findsOneWidget, reason: key);
    final bounds = tester.getRect(button);
    expect(bounds.top, closeTo(24, .001));
    expect(bounds.height, closeTo(48, .001));
    expect(bounds.right, lessThanOrEqualTo(320));
    if (previous != null) {
      expect(bounds.left, greaterThanOrEqualTo(previous.right - .001));
    }
    previous = bounds;
  }
  expect(
      tester
          .widget<IconButton>(find.byKey(const Key('mobile-player-view')))
          .color,
      onPage || !homeSelected ? Colors.grey : Colors.white);
  final more = tester
      .widget<PopupMenuButton<String>>(find.byKey(const Key('mobile-more')));
  expect((more.icon! as Icon).color, onPage ? Colors.white : Colors.grey);
}

void _expectPage(WidgetTester tester, String title) {
  _expectBar(tester, onPage: true);
  final header = find.text(title).first;
  expect(tester.getTopLeft(header).dy, greaterThanOrEqualTo(72));
  final text = tester.widget<Text>(header);
  expect(text.style!.fontFamily, 'monospace');
  expect(text.style!.fontWeight, FontWeight.bold);
  expect(find.byTooltip('Back'), findsNothing);
  expect(find.byType(BackButton), findsNothing);
}

void main() {
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (_) async => null));
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  testWidgets('all eight More pages share one nine-icon bar at 320 dp and 2x',
      (tester) async {
    final session = await _host(tester, textScale: 2);
    final owner = session.owner;
    for (final (key, title) in _pages) {
      await _openPage(tester, key);
      if (key == 'mobile-device-link') {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await _frame(tester);
        expect(session.deviceLink!.link.isListening, isFalse);
        expect(session.deviceLink!.link.peers, isEmpty);
      }
      _expectPage(tester, title);
      expect(session.owner, same(owner));
      await _home(tester);
      _expectBar(tester, onPage: false);
    }
    expect(
        session.commands.where((entry) =>
            const {'play', 'pause', 'playPause'}.contains(entry.first)),
        isEmpty);
    expect(session.owner!.error, isNull);
    expect(tester.takeException(), isNull);
    await _finish(tester, session);
  });

  testWidgets('license Back returns one page; Home pops every nested page',
      (tester) async {
    final session = await _host(tester);
    await _openPage(tester, 'mobile-about');
    final license = find.text('CrossAmp · Mozilla Public License 2.0');
    await tester.tap(license);
    await _frame(tester);
    _expectPage(tester, 'Mozilla Public License 2.0');
    expect(find.byType(BundledNoticePage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _frame(tester);
    expect(find.byType(BundledNoticePage, skipOffstage: false), findsNothing);
    expect(find.byType(CrossAmpAboutPage), findsOneWidget);
    await tester.tap(license);
    await _frame(tester);
    await _home(tester);
    expect(find.byType(CrossAmpAboutPage, skipOffstage: false), findsNothing);
    expect(find.byType(BundledNoticePage, skipOffstage: false), findsNothing);
    await _openPage(tester, 'mobile-system-logs');
    _expectPage(tester, 'System logs');
    await _home(tester);
    expect(tester.takeException(), isNull);
    await _finish(tester, session);
  });

  testWidgets('Transition length Back stays in transitions; Home goes root',
      (tester) async {
    final session = await _host(tester);
    await _openPage(tester, 'mobile-transition-settings');
    await tester.tap(find.text('Transition length'));
    await _frame(tester);
    _expectPage(tester, 'Transition length');
    await tester.binding.handlePopRoute();
    await _frame(tester);
    expect(find.byType(MobilePlayerMenu), findsOneWidget);
    _expectPage(tester, 'Transition between tracks');
    await tester.tap(find.text('Transition length'));
    await _frame(tester);
    await _home(tester);
    expect(find.byType(MobilePlayerMenu, skipOffstage: false), findsNothing);
    await _openPage(tester, 'mobile-transition-settings');
    _expectPage(tester, 'Transition between tracks');
    await _home(tester);
    expect(tester.takeException(), isNull);
    await _finish(tester, session);
  });

  for (final (key, flag, panelType) in [
    ('mobile-focus-playlist', 'playlistVisible', ClassicPlaylistPanel),
    ('mobile-focus-equalizer', 'eqVisible', ClassicEqualizerPanel),
  ]) {
    for (final initiallyOn in [false, true]) {
      testWidgets('$key from settings selects panel alreadyOn=$initiallyOn',
          (tester) async {
        final session = await _host(tester, panelsVisible: initiallyOn);
        await _openPage(tester, 'mobile-about');
        await tester.tap(find.byKey(Key(key)));
        await _frame(tester);
        await _frame(tester);
        expect(find.byType(CrossAmpPage, skipOffstage: false), findsNothing);
        expect(session.flag(flag), isTrue);
        expect(find.byType(panelType), findsOneWidget);
        await tester.tap(find.byKey(Key(key)));
        await _frame(tester);
        expect(session.flag(flag), isFalse);
        expect(find.byType(panelType), findsNothing);
        expect(tester.takeException(), isNull);
        await _finish(tester, session);
      });
    }
  }

  for (final karaoke in [false, true]) {
    testWidgets(
        'settings selects the already active ${karaoke ? 'karaoke' : 'visualizer'}',
        (tester) async {
      final session = await _host(tester);
      final key = karaoke ? 'mobile-karaoke-view' : 'mobile-visualization-view';
      await tester.tap(find.byKey(Key(key)));
      await _frame(tester);
      await _openPage(tester, 'mobile-about');
      await tester.tap(find.byKey(Key(key)));
      await _frame(tester);
      await _frame(tester);
      expect(find.byType(CrossAmpPage, skipOffstage: false), findsNothing);
      expect(
          tester.widget<IconButton>(find.byKey(Key(key))).isSelected, isTrue);
      if (karaoke) {
        expect(session.mobileKaraokeVisible, isTrue);
        expect(find.byKey(const Key('mobile-karaoke-surface')), findsOneWidget);
      } else {
        expect(session.visualizationVisibility.last, isTrue);
      }
      expect(tester.takeException(), isNull);
      await _finish(tester, session);
    });
  }

  testWidgets('settings swaps replace prior pages and ignore transition bursts',
      (tester) async {
    final session = await _host(tester);
    await _openPage(tester, 'mobile-about');
    await _openMore(tester);
    // The popup barrier must receive this tap before the shared Home button.
    await tester
        .tapAt(tester.getCenter(find.byKey(const Key('mobile-player-view'))));
    await _frame(tester);
    expect(find.byType(CrossAmpAboutPage), findsOneWidget);
    for (final key in [
      'mobile-skin-settings',
      'mobile-system-logs',
      'mobile-transition-settings',
    ]) {
      await _openPage(tester, key);
      expect(find.byType(CrossAmpAboutPage, skipOffstage: false), findsNothing);
      expect(find.byType(CrossAmpPage, skipOffstage: false), findsOneWidget);
    }
    await _openMore(tester);
    await tester.ensureVisible(find.byKey(const Key('mobile-about')));
    await tester.tap(find.byKey(const Key('mobile-about')));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.byKey(const Key('mobile-focus-playlist')));
    await tester.tap(find.byKey(const Key('mobile-player-view')));
    await _frame(tester);
    await _frame(tester);
    await _home(tester);
    await _openPage(tester, 'mobile-about');
    _expectPage(tester, 'About CrossAmp');
    expect(find.byType(CrossAmpPage, skipOffstage: false), findsOneWidget);
    await _home(tester);
    expect(tester.takeException(), isNull);
    await _finish(tester, session);
  });

  for (final (key, pageType) in [
    ('mobile-focus-player', MobileFullscreenPlayerPage),
    ('mobile-visualization-fullscreen', Scaffold),
    ('mobile-karaoke-fullscreen', KaraokePage),
  ]) {
    testWidgets('$key from settings hides bar and Back restores root geometry',
        (tester) async {
      final session = await _host(tester);
      final originalBar =
          tester.getRect(find.byKey(const Key('mobile-player-view')));
      await _openPage(tester, 'mobile-about');
      await tester.tap(find.byKey(Key(key)));
      await _frame(tester);
      await _frame(tester);
      expect(find.byKey(const Key('mobile-more'), skipOffstage: false),
          findsNothing);
      expect(find.byType(CrossAmpAboutPage, skipOffstage: false), findsNothing);
      final page = find.byType(pageType).last;
      final context = tester.element(page);
      expect(ModalRoute.of(context)!.settings.name,
          MobileNavigationController.fullscreenRouteName);
      expect(MediaQuery.paddingOf(context).top, 24,
          reason: 'Fullscreen keeps native inset without the 48 dp bar.');
      await tester.binding.handlePopRoute();
      await _frame(tester);
      await _frame(tester);
      expect(Navigator.of(tester.element(find.byType(MainWindowPage))).canPop(),
          isFalse);
      _expectBar(tester,
          onPage: false, homeSelected: key == 'mobile-focus-player');
      expect(tester.getRect(find.byKey(const Key('mobile-player-view'))),
          originalBar);
      expect(
          MediaQuery.paddingOf(
                  tester.element(find.byType(MobileSkinComposition)))
              .top,
          72);
      expect(
          tester.getTopLeft(find.byKey(const Key('mobile-player-surface'))).dy,
          greaterThanOrEqualTo(72));
      expect(tester.takeException(), isNull);
      await _finish(tester, session);
    });
  }
}
