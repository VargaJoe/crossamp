import 'dart:async';
import 'dart:ui';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/window_layout.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cross_amp/ui/main_window.dart';

class ResizeSession extends PlayerSession {
  ResizeSession({double skinScale = 1})
      : super(
            kind: 'playlist',
            window: WindowController.fromWindowId('resize'),
            rootId: 'root',
            owner: null) {
    data = {
      'scale': skinScale,
      'playlistWidth': 420.0,
      'playlistHeight': 320.0
    };
  }
  final commits = <Size>[];
  final errors = <String>[];
  List<Rect> targets = [];
  @override
  Future<List<Rect>> resizeTargets() async => targets;
  @override
  Future<void> start() async {}
  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    if (op == 'playlistSize') {
      commits.add(Size((args['width'] as num).toDouble(),
          (args['height'] as num).toDouble()));
    } else if (op == 'reportError') {
      errors.add(args['message'] as String);
    } else {
      throw StateError('Unexpected command $op');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  const screens = MethodChannel('dev.leanflutter.plugins/screen_retriever');
  late Size windowSize;
  late Offset windowPosition;
  late List<Size> writes;
  Future<void> Function()? beforeRead;
  Future<void> Function()? beforeWrite;
  var activeWrites = 0, maximumActiveWrites = 0;
  setUp(() {
    windowSize = const Size(420, 320);
    windowPosition = const Offset(100, 200);
    writes = [];
    beforeRead = null;
    beforeWrite = null;
    activeWrites = maximumActiveWrites = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getBounds') {
        await beforeRead?.call();
        return {
          'x': windowPosition.dx,
          'y': windowPosition.dy,
          'width': windowSize.width,
          'height': windowSize.height
        };
      }
      if (call.method == 'setBounds') {
        final args = call.arguments as Map;
        if (args.containsKey('x')) {
          windowPosition = Offset(
              (args['x'] as num).toDouble(), (args['y'] as num).toDouble());
        }
        if (!args.containsKey('width')) return null;
        activeWrites++;
        if (activeWrites > maximumActiveWrites) {
          maximumActiveWrites = activeWrites;
        }
        final size = Size((args['width'] as num).toDouble(),
            (args['height'] as num).toDouble());
        writes.add(size);
        try {
          await beforeWrite?.call();
          windowSize = size;
        } finally {
          activeWrites--;
        }
        return null;
      }
      if (call.method == 'setResizable' ||
          call.method == 'setMinimumSize' ||
          call.method == 'setMaximumSize') {
        return null;
      }
      throw StateError('Unexpected native method ${call.method}');
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(screens, (call) async {
      const display = {
        'id': 'primary',
        'size': {'width': 1920.0, 'height': 1080.0},
        'visiblePosition': {'dx': 0.0, 'dy': 0.0}
      };
      switch (call.method) {
        case 'getPrimaryDisplay':
          return display;
        case 'getAllDisplays':
          return {
            'displays': [display]
          };
        case 'getCursorScreenPoint':
          return {'dx': 100.0, 'dy': 200.0};
        default:
          throw StateError('Unexpected screen method ${call.method}');
      }
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(screens, null);
  });

  test('native drag updates both dimensions and commits only its final size',
      () async {
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(462, 342));
    expect(windowSize, const Size(470, 350));
    expect(session.commits, isEmpty);
    await session.updatePlaylistResize(const Offset(502, 372));
    await session.endPlaylistResize();
    expect(windowSize, const Size(510, 380));
    expect(session.commits, [const Size(510, 380)]);
    expect(session.errors, isEmpty);
    session.dispose();
  });

  test('playlist resize snaps to peer dimensions and releases from raw drag',
      () async {
    final session = ResizeSession()
      ..targets = [const Rect.fromLTWH(900, 700, 500, 400)];
    await session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(485, 383));
    expect(windowSize, const Size(500, 400));
    await session.updatePlaylistResize(const Offset(515, 414));
    expect(windowSize, const Size(523, 422));
    await session.updatePlaylistResize(const Offset(469, 370));
    expect(windowSize, const Size(477, 378));
    await session.endPlaylistResize();
    expect(session.commits, [const Size(477, 378)]);
    expect(session.errors, isEmpty);
    session.dispose();
  });

  test(
      'movement before initial bounds arrive and immediate release are retained',
      () async {
    final readGate = Completer<void>();
    beforeRead = () => readGate.future;
    final session = ResizeSession();
    final begin = session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(472, 352));
    final end = session.endPlaylistResize();
    expect(writes, isEmpty);
    readGate.complete();
    await Future.wait([begin, end]);
    expect(windowSize, const Size(480, 360));
    expect(session.commits, [const Size(480, 360)]);
    session.dispose();
  });

  test(
      'native writes coalesce rapid pointer movement without concurrent requests',
      () async {
    final gate = Completer<void>();
    var writeCount = 0;
    beforeWrite = () async {
      if (++writeCount == 1) await gate.future;
    };
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    final first = session.updatePlaylistResize(const Offset(422, 322));
    await Future<void>.delayed(Duration.zero);
    final second = session.updatePlaylistResize(const Offset(442, 342));
    final last = session.updatePlaylistResize(const Offset(482, 362));
    expect(writes, [const Size(430, 330)]);
    gate.complete();
    await Future.wait([first, second, last]);
    await session.endPlaylistResize();
    expect(writes, [const Size(430, 330), const Size(490, 370)]);
    expect(maximumActiveWrites, 1);
    expect(session.commits, [const Size(490, 370)]);
    session.dispose();
  });

  test('2x drag uses view movement once and persists logical dimensions',
      () async {
    windowSize = const Size(550, 464);
    final session = ResizeSession(skinScale: 2);
    await session.beginPlaylistResize(const Offset(534, 448));
    await session.updatePlaylistResize(const Offset(634, 508));
    await session.endPlaylistResize();
    expect(windowSize, const Size(650, 524));
    expect(session.commits, [const Size(325, 262)]);
    session.dispose();
  });

  test('window failure reports one recoverable error without publishing size',
      () async {
    beforeWrite = () async {
      throw PlatformException(code: 'window unavailable');
    };
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(462, 352));
    await session.endPlaylistResize();
    expect(session.commits, isEmpty);
    expect(session.errors, hasLength(1));
    expect(session.errors.single, contains('Could not resize playlist'));
    session.dispose();
  });

  test('dispose during pending native write cannot save stale geometry',
      () async {
    final gate = Completer<void>();
    beforeWrite = () => gate.future;
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    final update = session.updatePlaylistResize(const Offset(462, 352));
    await Future<void>.delayed(Duration.zero);
    session.dispose();
    gate.complete();
    await update;
    await session.endPlaylistResize();
    expect(session.commits, isEmpty);
    expect(session.errors, isEmpty);
  });

  test('repeated release while a bounds read is pending saves only once',
      () async {
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(452, 342));
    final gate = Completer<void>();
    beforeRead = () => gate.future;
    final first = session.endPlaylistResize();
    final second = session.endPlaylistResize();
    gate.complete();
    await Future.wait([first, second]);
    expect(session.commits, [const Size(460, 350)]);
    session.dispose();
  });

  test('failed old write does not cancel a new drag or publish a stale error',
      () async {
    final gate = Completer<void>();
    var writeCount = 0;
    beforeWrite = () async {
      if (++writeCount == 1) {
        await gate.future;
        throw PlatformException(code: 'old window write failed');
      }
    };
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    final oldUpdate = session.updatePlaylistResize(const Offset(452, 342));
    await Future<void>.delayed(Duration.zero);
    final newBegin = session.beginPlaylistResize(const Offset(412, 312));
    final newUpdate = session.updatePlaylistResize(const Offset(432, 332));
    gate.complete();
    await Future.wait([oldUpdate, newBegin, newUpdate]);
    await session.endPlaylistResize();
    expect(session.commits, [const Size(440, 340)]);
    expect(session.errors, isEmpty);
    session.dispose();
  });

  test('coalesced failed updates report the native error only once', () async {
    final gate = Completer<void>();
    beforeWrite = () async {
      await gate.future;
      throw PlatformException(code: 'window unavailable');
    };
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    final first = session.updatePlaylistResize(const Offset(452, 342));
    final second = session.updatePlaylistResize(const Offset(462, 352));
    gate.complete();
    await Future.wait([first, second]);
    await session.endPlaylistResize();
    expect(session.errors, hasLength(1));
    expect(session.commits, isEmpty);
    session.dispose();
  });

  test('shade drains a pending drag and preserves the expanded preference',
      () async {
    final gate = Completer<void>();
    var writeCount = 0;
    beforeWrite = () async {
      if (++writeCount == 1) await gate.future;
    };
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    final update = session.updatePlaylistResize(const Offset(462, 342));
    await Future<void>.delayed(Duration.zero);
    final shade = session.toggleShade();
    await session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(512, 412));
    final release = session.endPlaylistResize();
    await Future<void>.delayed(Duration.zero);
    expect(writes, [const Size(470, 350)],
        reason: 'Shade must wait for the in-flight pointer write');
    gate.complete();
    await Future.wait([update, shade, release]);
    expect(writes, [const Size(470, 350), const Size(420, 14)]);
    expect(windowSize, const Size(420, 14));
    expect(session.commits, isEmpty);
    expect(session.playlistHeight, 320);
    await session.toggleShade();
    expect(windowSize, const Size(420, 320));
    expect(maximumActiveWrites, 1);
    expect(session.errors, isEmpty);
    session.dispose();
  });

  test('scale replacement drains old writes and rejects their release',
      () async {
    final gate = Completer<void>();
    var writeCount = 0;
    beforeWrite = () async {
      if (++writeCount == 1) await gate.future;
    };
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    final update = session.updatePlaylistResize(const Offset(462, 342));
    await Future<void>.delayed(Duration.zero);
    session.data = {...session.data, 'scale': 2.0};
    final replacement = session.resize();
    final release = session.endPlaylistResize();
    await Future<void>.delayed(Duration.zero);
    expect(writes, [const Size(470, 350)]);
    gate.complete();
    await Future.wait([update, replacement, release]);
    await session.updatePlaylistResize(const Offset(612, 512));
    await session.endPlaylistResize();
    expect(writes, [const Size(470, 350), const Size(840, 640)]);
    expect(session.commits, isEmpty);
    expect(session.playlistWidth, 420);
    expect(session.playlistHeight, 320);
    await session.beginPlaylistResize(const Offset(822, 622));
    await session.updatePlaylistResize(const Offset(862, 642));
    await session.endPlaylistResize();
    expect(windowSize, const Size(880, 660));
    expect(session.commits, [const Size(440, 330)],
        reason: 'The next drag captures the replacement scale');
    expect(maximumActiveWrites, 1);
    expect(session.errors, isEmpty);
    session.dispose();
  });

  test('release bounds arriving after shade cannot publish its 14px height',
      () async {
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(462, 342));
    final gate = Completer<void>();
    beforeRead = () => gate.future;
    final release = session.endPlaylistResize();
    await Future<void>.delayed(Duration.zero);
    await session.toggleShade();
    expect(windowSize, const Size(420, 14));
    gate.complete();
    await release;
    expect(session.commits, isEmpty);
    expect(session.playlistHeight, 320);
    expect(session.errors, isEmpty);
    session.dispose();
  });

  test('shade invalidates movement queued before initial bounds arrive',
      () async {
    final gate = Completer<void>();
    beforeRead = () => gate.future;
    final session = ResizeSession();
    final begin = session.beginPlaylistResize(const Offset(412, 312));
    await session.updatePlaylistResize(const Offset(512, 412));
    final shade = session.toggleShade();
    final release = session.endPlaylistResize();
    expect(writes, isEmpty);
    gate.complete();
    await Future.wait([begin, shade, release]);
    expect(writes, [const Size(420, 14)]);
    expect(session.commits, isEmpty);
    expect(session.playlistHeight, 320);
    session.dispose();
  });

  test('readable dialog drains a drag and serializes queued scale geometry',
      () async {
    final writeGate = Completer<void>();
    final shown = Completer<void>();
    final dismiss = Completer<void>();
    var writeCount = 0;
    beforeWrite = () async {
      if (++writeCount == 1) await writeGate.future;
    };
    final session = ResizeSession();
    await session.beginPlaylistResize(const Offset(412, 312));
    final update = session.updatePlaylistResize(const Offset(462, 342));
    await Future<void>.delayed(Duration.zero);
    final dialog = session.withReadableDialog(() async {
      expect(windowSize, const Size(560, 360));
      shown.complete();
      await dismiss.future;
      return 'closed';
    });
    final release = session.endPlaylistResize();
    await Future<void>.delayed(Duration.zero);
    expect(shown.isCompleted, isFalse);
    expect(writes, [const Size(470, 350)]);
    writeGate.complete();
    await shown.future;
    await session.beginPlaylistResize(const Offset(552, 352));
    await session.updatePlaylistResize(const Offset(712, 452));
    await session.endPlaylistResize();
    session.data = {...session.data, 'scale': 2.0};
    final scale = session.resize();
    await Future<void>.delayed(Duration.zero);
    expect(writes, [const Size(470, 350), const Size(560, 360)],
        reason: 'Neither pointer input nor queued scale can resize the dialog');
    dismiss.complete();
    expect(await dialog, 'closed');
    await Future.wait([update, release, scale]);
    expect(writes, [
      const Size(470, 350),
      const Size(560, 360),
      const Size(470, 350),
      const Size(840, 640),
      const Size(840, 640)
    ]);
    expect(windowSize, const Size(840, 640));
    expect(windowPosition, const Offset(100, 200));
    expect(session.commits, isEmpty);
    expect(session.playlistWidth, 420);
    expect(session.playlistHeight, 320);
    expect(maximumActiveWrites, 1);
    expect(session.errors, isEmpty);
    session.dispose();
  });

  test('drag constraints and coordinate origin remain stable at both scales',
      () {
    for (final scale in [1.0, 2.0]) {
      final initial = const Size(420, 320) * scale;
      expect(
          playlistResizeTarget(initial, const Offset(10, 20),
              const Offset(-10000, -10000), scale),
          const Size(275, 116) * scale);
      expect(
          playlistResizeTarget(initial, const Offset(10, 20),
              const Offset(100000, 100000), scale),
          const Size(8192, 8192) * scale);
    }
  });

  for (final scale in [1.0, 2.0]) {
    for (final notice in ['error', 'transition', 'loading']) {
      testWidgets('$notice overlay leaves playlist grip usable at ${scale}x',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(420, 320) * scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        windowSize = const Size(420, 320) * scale;
        final session = ResizeSession(skinScale: scale);
        session.data.addAll({
          'playlistWidth': 420.0,
          'playlistHeight': 320.0,
          if (notice == 'error') 'error': 'unavailable source',
          if (notice == 'transition')
            'visibleTransitionNotice': 'Live stream uses Original',
        });
        session.loadingSkin = notice == 'loading';
        await tester
            .pumpWidget(MaterialApp(home: MainWindowPage(session: session)));
        await tester.pump();
        final down = tester.getCenter(find.byTooltip('Resize playlist'));
        // Bottom-right corner is close enough to intersect the old banner.
        final gesture =
            await tester.startGesture(down, kind: PointerDeviceKind.mouse);
        await tester.pump();
        await gesture.moveTo(down + Offset(40, 30) * scale);
        await tester.pump();
        await gesture.up();
        await tester.pump();
        expect(writes, [const Size(460, 350) * scale]);
        expect(session.commits, [const Size(460, 350)]);
        expect(session.errors, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        session.dispose();
      });
    }
  }
}
