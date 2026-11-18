import 'dart:async';

import 'package:cross_amp/ui/mobile/mobile_navigation_shell.dart';
import 'package:cross_amp/ui/mobile/mobile_route_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _bar = Key('shared-bar');
const _home = Key('shared-home');
const _more = Key('shared-more');
const _nativePadding = EdgeInsets.fromLTRB(11, 24, 13, 15);

Widget _page(String name, {bool preventBack = false}) => PopScope(
    canPop: !preventBack,
    child: Scaffold(
        body: SafeArea(
            child: SizedBox.expand(
                key: ValueKey('body-$name'), child: Text(name)))));

void _bind(MobileNavigationController controller, MobileRouteGuard guard,
        {Future<void> Function(MobileNavigationAction, bool)? onAction,
        Future<void> Function(String)? onMore}) =>
    controller.attach(controller,
        guard: guard,
        onAction: onAction ?? (_, __) async {},
        onMore: onMore ?? (_) async {},
        buildBar: (context, away) => SizedBox(
            key: _bar,
            child: Row(children: [
              IconButton(
                  key: _home,
                  tooltip: away ? 'Home' : 'Player',
                  onPressed: () =>
                      controller.select(MobileNavigationAction.home),
                  icon: const Icon(Icons.home)),
              IconButton(
                  tooltip: 'Playlist',
                  onPressed: () =>
                      controller.select(MobileNavigationAction.playlist),
                  icon: const Icon(Icons.queue_music)),
              PopupMenuButton<String>(
                  key: _more,
                  onSelected: controller.selectMore,
                  itemBuilder: (_) => const [
                        PopupMenuItem(value: 'about', child: Text('About'))
                      ]),
            ])));

Widget _host(MobileNavigationController controller) => MaterialApp(
    navigatorKey: controller.navigatorKey,
    navigatorObservers: [controller.observer],
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: _nativePadding),
        child: MobileNavigationShell(controller: controller, child: child!)),
    home: _page('root'));

Future<void> _push(
    WidgetTester tester, MobileNavigationController controller, String name,
    {bool fullscreen = false, bool preventBack = false}) async {
  unawaited(controller.navigatorKey.currentState!.push(MaterialPageRoute<void>(
      settings: RouteSettings(
          name: fullscreen
              ? MobileNavigationController.fullscreenRouteName
              : name),
      builder: (_) => _page(name, preventBack: preventBack))));
  await tester.pumpAndSettle();
}

void main() {
  test('unhosted bindings retain direct root callbacks', () async {
    final controller = MobileNavigationController();
    addTearDown(controller.dispose);
    final calls = <String>[];
    _bind(controller, MobileRouteGuard(),
        onAction: (action, fromPage) async {
          calls.add('$action:$fromPage');
        },
        onMore: (action) async => calls.add(action));
    await controller.select(MobileNavigationAction.playlist);
    await controller.selectMore('about');
    expect(calls, ['${MobileNavigationAction.playlist}:false', 'about']);
  });

  testWidgets('one shared bar survives settings and nested Back navigation',
      (tester) async {
    final controller = MobileNavigationController();
    addTearDown(controller.dispose);
    _bind(controller, MobileRouteGuard());
    await tester.pumpWidget(_host(controller));
    await tester.pumpAndSettle();
    expect(find.byKey(_bar), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(_bar)), const Offset(11, 24));
    expect(tester.getSize(find.byKey(_bar)).height, 48);
    expect(tester.getTopLeft(find.byKey(const ValueKey('body-root'))).dy, 72);
    expect(MediaQuery.paddingOf(tester.element(find.byKey(_bar))).top, 24);

    await _push(tester, controller, 'settings');
    await _push(tester, controller, 'legal');
    expect(controller.isAwayFromRoot, isTrue);
    expect(find.byKey(_bar), findsOneWidget);
    expect(find.text('legal'), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const ValueKey('body-legal'))).dy, 72);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('settings'), findsOneWidget);
    expect(controller.isAwayFromRoot, isTrue);
    expect(find.byKey(_bar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fullscreen removes the bar and restores native content padding',
      (tester) async {
    final controller = MobileNavigationController();
    addTearDown(controller.dispose);
    _bind(controller, MobileRouteGuard());
    await tester.pumpWidget(_host(controller));
    await tester.pumpAndSettle();
    await _push(tester, controller, 'fullscreen', fullscreen: true);
    expect(controller.isFullscreen, isTrue);
    expect(find.byKey(_bar), findsNothing);
    expect(tester.getTopLeft(find.byKey(const ValueKey('body-fullscreen'))).dy,
        24);

    controller.navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(controller.isFullscreen, isFalse);
    expect(find.byKey(_bar), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const ValueKey('body-root'))).dy, 72);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('popup menu and dialog barriers stay above the shared toolbar',
      (tester) async {
    final controller = MobileNavigationController();
    addTearDown(controller.dispose);
    var actions = 0;
    String? more;
    _bind(controller, MobileRouteGuard(),
        onAction: (_, __) async {
          actions++;
        },
        onMore: (value) async => more = value);
    await tester.pumpWidget(_host(controller));
    await tester.pumpAndSettle();
    await _push(tester, controller, 'settings');
    await tester.tap(find.byKey(_more));
    await tester.pumpAndSettle();
    expect(controller.hasModal, isTrue);
    await controller.select(MobileNavigationAction.home);
    expect(actions, 0);
    await tester.tapAt(tester.getCenter(find.byKey(_home)));
    await tester.pumpAndSettle();
    expect(actions, 0);
    expect(controller.hasModal, isFalse);
    expect(find.text('settings'), findsOneWidget);

    await tester.tap(find.byKey(_more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(more, 'about');
    expect(controller.isAwayFromRoot, isFalse);

    unawaited(showDialog<void>(
        context: controller.navigatorKey.currentState!.overlay!.context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(content: Text('Modal dialog'))));
    await tester.pumpAndSettle();
    expect(controller.hasModal, isTrue);
    await tester.tapAt(tester.getCenter(find.byKey(_home)));
    await tester.pumpAndSettle();
    expect(actions, 0);
    expect(find.text('Modal dialog'), findsOneWidget);
    controller.navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(controller.hasModal, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home unwinds all pages despite a local PopScope restriction',
      (tester) async {
    final controller = MobileNavigationController();
    addTearDown(controller.dispose);
    final fromPages = <bool>[];
    _bind(controller, MobileRouteGuard(), onAction: (_, fromPage) async {
      fromPages.add(fromPage);
      expect(controller.navigatorKey.currentState!.canPop(), isFalse);
    });
    await tester.pumpWidget(_host(controller));
    await tester.pumpAndSettle();
    await _push(tester, controller, 'menu', preventBack: true);
    await _push(tester, controller, 'nested', preventBack: true);
    await tester.tap(find.byKey(_home));
    await tester.pumpAndSettle();
    expect(fromPages, [true]);
    expect(controller.isAwayFromRoot, isFalse);
    expect(find.text('root'), findsOneWidget);
    expect(find.text('menu'), findsNothing);
    expect(find.text('nested'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home remains usable while a guarded route action is pending',
      (tester) async {
    final controller = MobileNavigationController();
    addTearDown(controller.dispose);
    final guard = MobileRouteGuard();
    var homes = 0;
    _bind(controller, guard, onAction: (action, fromPage) async {
      if (action == MobileNavigationAction.home) {
        expect(fromPage, isTrue);
        expect(guard.isTransitioning, isFalse);
        homes++;
      } else {
        await guard.run(() async {
          await guard.push(
              controller.navigatorKey.currentState!.overlay!.context,
              MaterialPageRoute<void>(builder: (_) => _page('leased')));
        });
      }
    });
    await tester.pumpWidget(_host(controller));
    await tester.pumpAndSettle();
    final opening = controller.select(MobileNavigationAction.playlist);
    await tester.pumpAndSettle();
    expect(find.text('leased'), findsOneWidget);
    expect(guard.isTransitioning, isFalse);
    await tester.tap(find.byKey(_home));
    await tester.pumpAndSettle();
    await opening;
    expect(homes, 1);
    expect(controller.isAwayFromRoot, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('transitions and duplicate preparations reject extra actions',
      (tester) async {
    final controller = MobileNavigationController();
    addTearDown(controller.dispose);
    final guard = MobileRouteGuard();
    var actions = 0;
    _bind(controller, guard, onAction: (_, __) async => actions++);
    await tester.pumpWidget(_host(controller));
    await tester.pumpAndSettle();
    final blocked = Completer<void>();
    final lease = guard.run(() => blocked.future);
    await controller.select(MobileNavigationAction.playlist);
    expect(actions, 0);
    blocked.complete();
    await lease;
    await _push(tester, controller, 'settings');
    final first = controller.select(MobileNavigationAction.home);
    final second = controller.select(MobileNavigationAction.playlist);
    await tester.pumpAndSettle();
    await Future.wait([first, second]);
    expect(actions, 1);
    expect(controller.isAwayFromRoot, isFalse);
    expect(tester.takeException(), isNull);
  });
}
