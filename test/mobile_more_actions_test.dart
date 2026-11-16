import 'dart:async';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/system_controls.dart';
import 'package:cross_amp/ui/about_page.dart';
import 'package:cross_amp/ui/auxiliary_content.dart';
import 'package:cross_amp/ui/device_link_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/mobile/mobile_player_menu.dart';
import 'package:cross_amp/ui/system_controls_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

const _moreKeys = [
  'mobile-visualization-settings',
  'mobile-karaoke-settings',
  'mobile-system-controls',
  'mobile-device-link',
  'mobile-transition-settings',
  'mobile-skin-settings',
  'mobile-system-logs',
  'mobile-about',
];

// Start only the UI composition. The menu builders and app-owned routes are
// real; command recording substitutes for audio changes and the skin picker.
class _MoreSession extends PlayerSession {
  _MoreSession()
      : super(
            kind: 'main',
            window: null,
            rootId: 'main',
            owner: PlayerController(
                backend: FakeAudioBackend(),
                storage: File('test/unused-more-player.json'),
                poll: false)) {
    data = {
      'transitionMode': 'original',
      'transitionDurationMs': 5000,
    };
    systemControls = SystemControls(
        storage: File('test/unused-more-system.json'),
        command: command,
        platform: SystemPlatform.windows);
  }

  final commands = <List<Object>>[];
  final auxiliaryPanels = <String>[];
  Future<void> Function()? pickSkin;

  @override
  Future<void> start() async {}

  @override
  Future<List<AudioOutput>> outputDevices() async => [];

  @override
  Future<void> showAuxiliary(String panel) async {
    auxiliaryPanels.add(panel);
    await onShowMobileAuxiliary?.call(panel);
  }

  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    commands.add([op, Map<String, dynamic>.from(args)]);
    switch (op) {
      case 'transition':
        if (args.containsKey('mode')) data['transitionMode'] = args['mode'];
        if (args.containsKey('durationMs')) {
          data['transitionDurationMs'] = args['durationMs'];
        }
        notifyListeners();
      case 'skin':
        await pickSkin?.call();
      case 'defaultSkin':
        break;
      default:
        await super.command(op, args);
    }
  }

  @override
  void dispose() {
    final player = owner!;
    super.dispose();
    player.dispose();
  }
}

Future<void> _frame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<_MoreSession> _host(WidgetTester tester,
    {double scale = 1, Size size = const Size(320, 640)}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final session = _MoreSession();
  addTearDown(session.dispose);
  await tester.pumpWidget(MaterialApp(
      builder: (context, child) => CrossAmpFeatureScope(
          mobile: true,
          child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!)),
      home: MainWindowPage(session: session)));
  await _frame(tester);
  return session;
}

Future<void> _openMore(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('mobile-more')));
  await _frame(tester);
}

Future<void> _openAction(WidgetTester tester, String key) async {
  await _openMore(tester);
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await _frame(tester);
  await tester.tap(target);
  await _frame(tester);
}

Future<void> _backToRoot(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _frame(tester);
  expect(find.byKey(const Key('mobile-more')).hitTestable(), findsOneWidget);
  expect(Navigator.of(tester.element(find.byType(MainWindowPage))).canPop(),
      isFalse);
}

void main() {
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (_) async => null));
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  testWidgets('every More entry is reachable at 320 dp and 2x text',
      (tester) async {
    await _host(tester, scale: 2, size: const Size(320, 400));
    await _openMore(tester);
    expect(
        tester
            .widgetList<PopupMenuItem<String>>(
                find.byType(PopupMenuItem<String>))
            .map((item) => item.key),
        _moreKeys.map(Key.new));
    expect(
        tester
            .widgetList<PopupMenuItem<String>>(
                find.byType(PopupMenuItem<String>))
            .every((item) => item.enabled),
        isTrue);
    for (final key in _moreKeys) {
      final item = find.byKey(Key(key));
      await tester.ensureVisible(item);
      await _frame(tester);
      expect(item.hitTestable(), findsOneWidget, reason: key);
    }
    final scrollable = find.descendant(
        of: find.byType(SingleChildScrollView).last,
        matching: find.byType(Scrollable));
    expect(tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
        reason: 'The final About entry is reached by scrolling the popup.');
    await _backToRoot(tester);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('More transitions dispatch existing mode and duration commands',
      (tester) async {
    final session = await _host(tester);
    await _openAction(tester, 'mobile-transition-settings');
    expect(find.byType(MobilePlayerMenu), findsOneWidget);
    expect(find.text('Transition between tracks'), findsOneWidget);
    await tester.tap(find.text('Crossfade'));
    await _frame(tester);
    expect(session.commands, [
      [
        'transition',
        {'mode': 'crossfade'}
      ]
    ]);
    expect(find.byType(MobilePlayerMenu), findsNothing);

    // Reopening immediately also proves the previous route lease was released.
    await _openAction(tester, 'mobile-transition-settings');
    await tester.tap(find.text('Transition length'));
    await _frame(tester);
    await tester.ensureVisible(find.text('8 seconds'));
    await tester.tap(find.text('8 seconds'));
    await _frame(tester);
    expect(session.commands, [
      [
        'transition',
        {'mode': 'crossfade'}
      ],
      [
        'transition',
        {'durationMs': 8000}
      ],
    ]);
    expect(find.byType(MobilePlayerMenu), findsNothing);
    expect(Navigator.of(tester.element(find.byType(MainWindowPage))).canPop(),
        isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('More skin actions close their menu before opening the picker',
      (tester) async {
    final session = await _host(tester);
    final picker = Completer<void>();
    var pickerOpened = false;
    session.pickSkin = () async {
      expect(find.byType(MobilePlayerMenu, skipOffstage: false), findsNothing);
      expect(Navigator.of(tester.element(find.byType(MainWindowPage))).canPop(),
          isFalse);
      pickerOpened = true;
      await picker.future;
    };
    await _openAction(tester, 'mobile-skin-settings');
    expect(find.text('Skins'), findsOneWidget);
    await tester.tap(find.text('Load Winamp skin...  Ctrl+K'));
    await _frame(tester);
    expect(pickerOpened, isTrue);
    expect(session.commands, [
      ['skin', <String, dynamic>{}]
    ]);
    picker.complete();
    await _frame(tester);
    await _openAction(tester, 'mobile-skin-settings');
    await tester.tap(find.text('Use CrossAmp default skin'));
    await _frame(tester);
    expect(session.commands, [
      ['skin', <String, dynamic>{}],
      ['defaultSkin', <String, dynamic>{}],
    ]);
    expect(find.byType(MobilePlayerMenu), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('More opens system controls, device link, logs and About routes',
      (tester) async {
    final session = await _host(tester);
    await _openAction(tester, 'mobile-system-controls');
    expect(find.byType(SystemControlsPage), findsOneWidget);
    expect(session.commands.last, ['systemControls', <String, dynamic>{}]);
    await _backToRoot(tester);
    expect(find.byType(SystemControlsPage), findsNothing);

    await _openAction(tester, 'mobile-device-link');
    // Read the host network list, but never enable a listener or pair a peer.
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await _frame(tester);
    expect(find.byType(DeviceLinkPage), findsOneWidget);
    expect(session.commands.last, ['deviceLink', <String, dynamic>{}]);
    expect(session.deviceLink!.link.isListening, isFalse);
    expect(session.deviceLink!.link.peers, isEmpty);
    await _backToRoot(tester);
    expect(find.byType(DeviceLinkPage), findsNothing);

    await _openAction(tester, 'mobile-system-logs');
    expect(find.byType(SystemLogsContent), findsOneWidget);
    expect(session.auxiliaryPanels, ['systemLogs']);
    await _backToRoot(tester);
    expect(find.byType(SystemLogsContent), findsNothing);

    await _openAction(tester, 'mobile-about');
    expect(find.byType(CrossAmpAboutPage), findsOneWidget);
    expect(session.commands.last, ['about', <String, dynamic>{}]);
    await _backToRoot(tester);
    expect(find.byType(CrossAmpAboutPage), findsNothing);
    await _openAction(tester, 'mobile-transition-settings');
    expect(find.byType(MobilePlayerMenu), findsOneWidget,
        reason: 'Every returned page must release its route lease.');
    await _backToRoot(tester);
    expect(session.owner!.error, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    // The session outlives individual routes; release its idle device expiry
    // timer before the widget binding checks for pending fake timers.
    session.deviceLink!.dispose();
    session.deviceLink = null;
  });
}
