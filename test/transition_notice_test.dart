import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/skin/skin_panels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

class NoticeController extends PlayerController {
  NoticeController(AudioBackend backend, File storage)
      : super(backend: backend, storage: storage, poll: false);
  @override
  void scheduleSave() {}
}

/// Simulates the owner broadcast between engines; native geometry is covered
/// separately by the Windows Release fixture smoke.
class NoticeSession extends PlayerSession {
  NoticeSession(String kind, this.controller, {this.main})
      : super(
            kind: kind,
            rootId: '',
            window: null,
            owner: kind == 'main' ? controller : null) {
    data = controller.toJson();
    controller.addListener(refresh);
  }
  final PlayerController controller;
  final NoticeSession? main;
  final forwarded = <String>[];
  int readableDialogs = 0;
  final shownAuxiliary = <String>[];
  void refresh() {
    data = controller.toJson();
    notifyListeners();
  }

  @override
  bool get desktop => true;
  @override
  Future<void> start() async {}
  @override
  Future<void> showAuxiliary(String panel) async {
    shownAuxiliary.add(panel);
  }

  @override
  Future<void> command(String op, [Map<String, dynamic> args = const {}]) {
    forwarded.add(op);
    return main == null ? super.command(op, args) : main!.command(op, args);
  }

  @override
  Future<T> withReadableDialog<T>(Future<T> Function() show) {
    readableDialogs++;
    return show();
  }

  @override
  void dispose() {
    controller.removeListener(refresh);
    super.dispose();
  }
}

void main() {
  test('non-desktop message details keep the existing readable callback',
      () async {
    final session =
        PlayerSession(kind: 'main', window: null, rootId: '', owner: null);
    String? shown;
    session.onShowMessage = (message) async {
      shown = message;
    };
    await session.showSystemMessage('Mobile message');
    expect(shown, 'Mobile message');
    expect(session.systemLog.entries, isEmpty);
    session.dispose();
  });
  late Directory directory;
  late FakeAudioBackend backend;
  late PlayerController player;
  const message = 'Live boundary: Original transition is used safely.';
  const notice = Playback(
      path: 'radio',
      status: 'playing',
      transitionOutgoingPath: 'song',
      transitionIncomingPath: 'radio',
      transitionNotice: message);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crossamp-notice-');
    backend = FakeAudioBackend();
    player = NoticeController(backend, File('${directory.path}/state.json'));
  });
  tearDown(() async {
    player.dispose();
    await directory.delete(recursive: true);
  });

  testWidgets(
      'notice expires despite repeated backend polling and retains details',
      (tester) async {
    backend.state = notice;
    await player.pollNow();
    expect(player.visibleTransitionNotice, message);
    await tester.pump(const Duration(seconds: 6));
    await player.pollNow();
    await tester.pump(const Duration(seconds: 6));
    expect(player.visibleTransitionNotice, isNull);
    await player.pollNow();
    expect(player.visibleTransitionNotice, isNull);
    expect(player.playback.transitionNotice, message);
    expect(player.latestTransitionNotice, message);
  });

  test(
      'dismissal survives identical snapshots; a later boundary is a new notice',
      () async {
    backend.state = notice;
    await player.pollNow();
    final first = player.transitionNoticeRevision;
    player.dismissTransitionNotice(expectedRevision: first);
    await player.pollNow();
    expect(player.visibleTransitionNotice, isNull);
    backend.state = const Playback(path: 'radio', status: 'playing');
    await player.pollNow();
    backend.state = notice;
    await player.pollNow();
    expect(player.visibleTransitionNotice, message);
    expect(player.transitionNoticeRevision, greaterThan(first));
    player.dismissTransitionNotice(expectedRevision: first);
    expect(player.visibleTransitionNotice, message,
        reason: 'A stale click must not dismiss a newer boundary');
    await player.save();
    final saved = jsonDecode(await player.storage.readAsString()) as Map;
    expect(saved.containsKey('visibleTransitionNotice'), false);
    expect(saved.containsKey('latestTransitionNotice'), false);
    expect(saved.containsKey('transitionNoticeRevision'), false);
  });

  testWidgets(
      'new notice gets a fresh lifetime and old timers cannot dismiss it',
      (tester) async {
    backend.state = notice;
    await player.pollNow();
    await tester.pump(const Duration(seconds: 10));
    backend.state = const Playback(
        path: 'second-radio',
        status: 'playing',
        transitionOutgoingPath: 'radio',
        transitionIncomingPath: 'second-radio',
        transitionNotice: message);
    await player.pollNow();
    await tester.pump(const Duration(seconds: 3));
    expect(player.visibleTransitionNotice, message);
    await tester.pump(const Duration(seconds: 9));
    expect(player.visibleTransitionNotice, isNull);
  });

  test('overlap midpoint and completion do not reopen a dismissed notice',
      () async {
    backend.state = const Playback(
        path: 'outgoing',
        status: 'playing',
        transitionOutgoingPath: 'outgoing',
        transitionIncomingPath: 'incoming',
        transitionNotice: message);
    await player.pollNow();
    final revision = player.transitionNoticeRevision;
    player.dismissTransitionNotice();
    backend.state = const Playback(
        path: 'incoming',
        status: 'playing',
        transitionOutgoingPath: 'outgoing',
        transitionIncomingPath: 'incoming',
        transitionNotice: message);
    await player.pollNow();
    expect(player.visibleTransitionNotice, isNull);
    expect(player.transitionNoticeRevision, revision);
    backend.state = const Playback(
        path: 'incoming', status: 'playing', transitionNotice: message);
    await player.pollNow();
    expect(player.visibleTransitionNotice, isNull);
    expect(player.transitionNoticeRevision, revision);
  });

  testWidgets('notice click dismisses every panel and menu still opens details',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 360);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    backend.state = notice;
    await player.pollNow();
    final root = NoticeSession('main', player);
    final eq = NoticeSession('equalizer', player, main: root);
    final playlist = NoticeSession('playlist', player, main: root);
    final sessions = [root, eq, playlist];
    await tester.pumpWidget(MaterialApp(
        home: Row(children: [
      for (final session in sessions)
        SizedBox(
            width: 275, height: 232, child: MainWindowPage(session: session)),
    ])));
    await tester.pump();
    expect(
        find.byKey(const Key('dismiss-transition-notice')), findsNWidgets(3));
    await tester.tap(find.byKey(const Key('dismiss-transition-notice')).last);
    await tester.pump();
    expect(playlist.forwarded, contains('dismissTransitionNotice'));
    expect(find.byKey(const Key('dismiss-transition-notice')), findsNothing);
    await player.pollNow();
    await tester.pump();
    expect(find.byKey(const Key('dismiss-transition-notice')), findsNothing);
    root.shaded = true;
    root.refresh();
    await tester.pump();
    expect(tester.widget<ClassicMainPanel>(find.byType(ClassicMainPanel)).title,
        isNot(contains(message)),
        reason: 'Shade title must respect dismissal');
    root.shaded = false;
    root.refresh();
    await tester.pump();
    final item = playlist
        .buildMenu()
        .items!
        .singleWhere((i) => i.label == 'Last transition details...');
    item.onClick!(item);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(MessageDetailsDialog), findsNothing);
    expect(root.systemLog.entries.last['message'], message);
    expect(root.shownAuxiliary, contains('systemLogs'));
    expect(root.readableDialogs, 0);
    expect(playlist.readableDialogs, 0);
    expect(find.byType(MessageDetailsDialog), findsNothing);
    expect(find.byKey(const Key('dismiss-transition-notice')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    for (final session in sessions) {
      session.dispose();
    }
  });

  testWidgets(
      'auxiliary error details open system logs and dismiss error banners',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    player.reportError('Connection refused');
    final root = NoticeSession('main', player);
    final playlist = NoticeSession('playlist', player, main: root);
    await tester.pumpWidget(MaterialApp(
        home: Row(children: [
      for (final session in [root, playlist])
        SizedBox(
            width: 275, height: 232, child: MainWindowPage(session: session)),
    ])));
    await tester.pump();
    await tester.tap(find.text('Hiba · részletek').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(playlist.forwarded, contains('messageDetails'));
    expect(root.readableDialogs, 0);
    expect(playlist.readableDialogs, 0);
    expect(find.byType(MessageDetailsDialog), findsNothing);
    expect(root.systemLog.entries.last['message'], 'Connection refused');
    expect(root.shownAuxiliary, contains('systemLogs'));
    expect(player.error, isNull);
    await tester.pump();
    expect(find.text('Hiba · részletek'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    root.dispose();
    playlist.dispose();
  });

  testWidgets(
      'forwarding skin error to system logs clears the auxiliary notice',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final root = NoticeSession('main', player);
    final playlist = NoticeSession('playlist', player, main: root);
    playlist.skinError = 'Playlist skin unavailable';
    await tester.pumpWidget(MaterialApp(
        home: Row(children: [
      for (final session in [root, playlist])
        SizedBox(
            width: 275, height: 232, child: MainWindowPage(session: session)),
    ])));
    await tester.pump();
    await tester.tap(find.text('Hiba · részletek'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(MessageDetailsDialog), findsNothing);
    expect(root.systemLog.entries.last['message'], 'Playlist skin unavailable');
    expect(root.shownAuxiliary, contains('systemLogs'));
    await tester.pump();
    expect(playlist.skinError, isNull);
    expect(find.text('Hiba · részletek'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    root.dispose();
    playlist.dispose();
  });
}
