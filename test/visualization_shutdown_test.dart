import 'dart:async';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/visualization_library.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

// These tests exercise PlayerSession lifecycle contracts with native channels
// mocked. They do not establish native window or renderer behavior.
class _Owner extends PlayerController {
  _Owner(FakeAudioBackend backend)
      : super(
            backend: backend,
            storage: File('unused-player-shutdown-settings.json'),
            poll: false) {
    playlistVisible = false;
  }

  int saves = 0;

  @override
  Future<void> initialize() async {}

  @override
  void scheduleSave() {}

  @override
  Future<void> save() async => saves++;
}

class _Session extends PlayerSession {
  _Session(_Owner owner)
      : super(kind: 'main', rootId: 'main', window: null, owner: owner);

  bool nativeDesktop = false;

  @override
  bool get desktop => nativeDesktop;

  Future<void> startForLifecycle() async {
    // Run real startup to establish its private started state, while omitting
    // plugin registration and disk-backed visualization initialization.
    await super.start();
    nativeDesktop = true;
  }
}

class _Visualization extends VisualizationService {
  _Visualization()
      : super(
            storage: File('unused-visualization-shutdown-settings.json'),
            library: VisualizationLibrary(
                root: Directory('unused-visualization-imports'),
                bundledDirectory: Directory('unused-visualization-presets')));

  Object? saveFailure;

  @override
  Future<void> save() async {
    if (saveFailure != null) throw saveFailure!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const visualizations = MethodChannel('crossamp/visualizations');
  const lifecycle = MethodChannel('crossamp/lifecycle');
  const windows = MethodChannel('window_manager');
  const screens = MethodChannel('dev.leanflutter.plugins/screen_retriever');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeAudioBackend backend;
  late _Owner owner;
  late _Session session;
  late _Visualization visualization;
  late List<String> calls;
  late List<bool> visibility;
  Future<void> Function()? nativeClose;

  void createSession() {
    // Construct command futures in the widget test's fake async zone.
    backend = FakeAudioBackend();
    owner = _Owner(backend);
    visualization = _Visualization();
    session = _Session(owner)..visualizations = visualization;
  }

  setUp(() {
    calls = [];
    visibility = [];
    nativeClose = null;
    messenger.setMockMethodCallHandler(visualizations, (call) async {
      if (call.method == 'close') {
        calls.add('visualization.close');
        await nativeClose?.call();
      } else if (call.method == 'command') {
        final arguments = call.arguments as Map;
        if (arguments['op'] == 4) visibility.add(arguments['a'] == 1);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(lifecycle, (call) async {
      calls.add('lifecycle.${call.method}');
      return null;
    });
    messenger.setMockMethodCallHandler(windows, (call) async {
      if (call.method == 'getBounds') {
        return {'x': 100.0, 'y': 200.0, 'width': 275.0, 'height': 116.0};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(screens, (call) async {
      const display = {
        'id': 'primary',
        'size': {'width': 1920.0, 'height': 1080.0},
        'visibleSize': {'width': 1920.0, 'height': 1040.0},
        'visiblePosition': {'dx': 0.0, 'dy': 0.0}
      };
      if (call.method == 'getPrimaryDisplay') return display;
      if (call.method == 'getCursorScreenPoint') {
        return {'dx': 100.0, 'dy': 200.0};
      }
      if (call.method == 'getAllDisplays') {
        return {
          'displays': [display]
        };
      }
      return null;
    });
  });

  tearDown(() {
    session.dispose();
    owner.dispose();
    for (final channel in [visualizations, lifecycle, windows, screens]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  for (final failure in ['native close', 'preferences save']) {
    testWidgets('shutdown continues after visualization $failure fails',
        (tester) async {
      createSession();
      session.nativeDesktop = true;
      final error = StateError('$failure failed');
      if (failure == 'native close') {
        nativeClose = () async => throw PlatformException(code: 'close_failed');
      } else {
        visualization.saveFailure = error;
      }
      final trace = <String>[];
      final closing = session.closeAll(trace: trace.add);
      await tester.pump();
      await closing;

      expect(backend.calls, ['stop']);
      expect(owner.saves, 1);
      expect(calls, ['visualization.close', 'lifecycle.shutdown']);
      expect(trace.where((entry) => entry.startsWith('saveOrCloseFailed:')),
          hasLength(1));
      expect(trace.last, 'nativeReturned');
      await session.closeAll();
      expect(
          calls.where((entry) => entry == 'lifecycle.shutdown'), hasLength(1));
    }, skip: !Platform.isWindows);
  }

  testWidgets('shutdown bounds a stalled visualization close', (tester) async {
    createSession();
    session.nativeDesktop = true;
    final closeGate = Completer<void>();
    nativeClose = () => closeGate.future;
    final closing = session.closeAll();
    await tester.pump();
    expect(calls, ['visualization.close']);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(calls, ['visualization.close']);
    await tester.pump(const Duration(milliseconds: 1));
    await closing;
    expect(calls, ['visualization.close', 'lifecycle.shutdown']);
    expect(backend.calls, ['stop']);

    // Finish the mocked native operation so no pending work leaks between tests.
    closeGate.complete();
    await tester.pump();
  }, skip: !Platform.isWindows);

  testWidgets('nested readable dialog resumes visualization after an exception',
      (tester) async {
    createSession();
    await tester.runAsync(session.startForLifecycle);
    visualization.opened = true;
    final failure = StateError('dialog failed');
    final duringDialog = <List<bool>>[];
    final dialog = session.withReadableDialog(() async {
      duringDialog.add(List.of(visibility));
      await session.withReadableDialog(() async {
        duringDialog.add(List.of(visibility));
      });
      duringDialog.add(List.of(visibility));
      throw failure;
    });
    final assertion = expectLater(dialog, throwsA(same(failure)));
    await tester.pump();
    await assertion;
    expect(duringDialog, [
      [false],
      [false],
      [false]
    ]);
    expect(visibility, [false, true]);
  });

  testWidgets('restore resumes a visualization hidden by minimizing main',
      (tester) async {
    createSession();
    await tester.runAsync(session.startForLifecycle);
    visualization.opened = true;
    session.onWindowMinimize();
    await tester.pump();
    expect(visibility, [false]);
    expect(session.minimized, isTrue);
    session.onWindowRestore();
    await tester.pump();
    expect(visibility, [false, true]);
    expect(session.minimized, isFalse);
  });

  testWidgets('dismissing a dialog keeps visualization hidden while minimized',
      (tester) async {
    createSession();
    await tester.runAsync(session.startForLifecycle);
    visualization.opened = true;
    final dialog = session.withReadableDialog(() async {
      session.onWindowMinimize();
      return 'dismissed';
    });
    await tester.pump();
    expect(await dialog, 'dismissed');
    expect(visibility, [false]);
    session.onWindowRestore();
    await tester.pump();
    expect(visibility, [false, true]);
  });
}
