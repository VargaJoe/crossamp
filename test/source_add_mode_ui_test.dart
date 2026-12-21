import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

class RecordingSourceController extends PlayerController {
  RecordingSourceController()
      : super(
            backend: FakeAudioBackend(),
            storage: File('unused.json'),
            poll: false);
  final additions = <(String, SourceAddMode?)>[];

  @override
  Future<void> addFiles(List<String> paths,
      {bool autoplay = true,
      SourceAddMode? mode,
      bool Function()? accepts}) async {
    additions.add(('files', mode));
  }

  @override
  Future<void> addFolder(String path,
      {SourceAddMode? mode, bool Function()? accepts}) async {
    additions.add(('folder', mode));
  }

  @override
  Future<void> addSource(MediaSource source,
      {bool autoplay = true, SourceAddMode? mode, String? title}) async {
    additions.add(('stream', mode));
  }
}

class ModeDialogSession extends PlayerSession {
  ModeDialogSession(PlayerController owner,
      {bool desktop = false, this.resizeView})
      : super(
            kind: 'main',
            rootId: 'main',
            owner: owner,
            window: desktop ? WindowController.fromWindowId('main') : null);
  final void Function(bool)? resizeView;
  @override
  Future<void> start() async => data = owner!.toJson();
  @override
  Future<void> resize() async => resizeView?.call(shaded);
}

class SourceTestPicker extends FilePicker {
  int filesOpened = 0, foldersOpened = 0;
  bool cancel = false;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    filesOpened++;
    return cancel
        ? null
        : FilePickerResult(
            [PlatformFile(name: 'song.mp3', size: 1, path: 'song.mp3')]);
  }

  @override
  Future<String?> getDirectoryPath(
      {String? dialogTitle,
      bool lockParentWindow = false,
      String? initialDirectory}) async {
    foldersOpened++;
    return cancel ? null : 'album';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('contextual_menu');
  late FilePicker originalPicker;
  late SourceTestPicker picker;

  // Flutter's test runner does not register the desktop picker plugin.
  setUpAll(() => FilePicker.platform = SourceTestPicker());
  setUp(() {
    originalPicker = FilePicker.platform;
    FilePicker.platform = picker = SourceTestPicker();
  });
  tearDown(() {
    FilePicker.platform = originalPicker;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('all native source actions offer and forward each addition mode',
      () async {
    final owner = RecordingSourceController();
    final session = ModeDialogSession(owner, desktop: true);
    Map? opened;
    session.onAddStream = (mode) => owner.addSource(
        MediaSource.remote('https://example.test/radio'),
        mode: mode);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'popUp');
      opened = call.arguments as Map;
      return null;
    });
    try {
      for (final op in ['files', 'folder', 'stream']) {
        for (final mode in SourceAddMode.values) {
          owner.additions.clear();
          final beforePickers = picker.filesOpened + picker.foldersOpened;
          await session.command(op);
          expect(owner.additions, isEmpty);
          expect(picker.filesOpened + picker.foldersOpened, beforePickers);
          final items = (opened!['menu'] as Map)['items'] as List;
          expect(items.skip(2).map((item) => (item as Map)['label']), [
            'Replace queue and play',
            'Append and play',
            'Append, keep playback',
            'Play next (Shuffle off)',
          ]);
          final selected = items[mode.index + 2] as Map;
          await messenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                  MethodCall('onMenuItemClick', {'id': selected['id']})),
              (_) {});
          await Future<void>.delayed(Duration.zero);
          expect(owner.additions, [(op, mode)]);
          expect(owner.error, isNull);
        }
      }
    } finally {
      session.dispose();
      owner.dispose();
    }
  });

  test('cancel mode or file/folder picker never submits an addition', () async {
    final owner = RecordingSourceController();
    final session = ModeDialogSession(owner, desktop: true);
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    try {
      for (final op in ['files', 'folder', 'stream']) {
        await session.command(op); // Native popup dismissed without selection.
      }
      expect(picker.filesOpened + picker.foldersOpened, 0);
      picker.cancel = true;
      for (final op in ['files', 'folder']) {
        await session
            .command(op, {'addMode': SourceAddMode.replaceAndPlay.name});
      }
      expect(owner.additions, isEmpty);
      expect(owner.error, isNull);
    } finally {
      session.dispose();
      owner.dispose();
    }
  });

  test('auxiliary window forwards the explicit addition mode to main',
      () async {
    final session = PlayerSession(
        kind: 'playlist', rootId: 'main', window: null, owner: null);
    const windowChannel =
        MethodChannel('mixin.one/desktop_multi_window/channels');
    MethodCall? received;
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      received = call;
      return true;
    });
    try {
      await session
          .command('folder', {'addMode': SourceAddMode.appendKeepState.name});
      expect((received!.arguments as Map)['arguments'], {
        'op': 'folder',
        'args': {'addMode': 'appendKeepState'}
      });
    } finally {
      messenger.setMockMethodCallHandler(windowChannel, null);
      session.dispose();
    }
  });

  testWidgets('compact Flutter mode chooser fits and submits each stream mode',
      (tester) async {
    tester.view.physicalSize = const Size(275, 116);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final owner = RecordingSourceController();
    final session = ModeDialogSession(owner);
    try {
      await tester.pumpWidget(MaterialApp(
          builder: (_, child) =>
              CrossAmpFeatureScope(mobile: false, child: child!),
          home: MainWindowPage(session: session)));
      await tester.pump();
      for (final mode in SourceAddMode.values) {
        final adding = session.command('stream');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(SourceAddModeDialog), findsOneWidget);
        expect(find.byType(AddStreamDialog), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text(mode.label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(AddStreamDialog), findsOneWidget);
        await tester.enterText(
            find.byType(TextField), 'https://example.test/radio');
        await tester.pump();
        await tester.ensureVisible(find.text('Add stream'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Add stream'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await adding;
        expect(owner.additions.last, ('stream', mode));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      expect(session.onChooseAddMode, isNull);
    } finally {
      session.dispose();
      owner.dispose();
    }
  });

  testWidgets('cancel in shaded Flutter chooser restores shade without adding',
      (tester) async {
    tester.view.physicalSize = const Size(275, 14);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final owner = RecordingSourceController();
    final session = ModeDialogSession(owner, resizeView: (shaded) {
      tester.view.physicalSize = Size(275, shaded ? 14 : 116);
    })
      ..shaded = true;
    try {
      await tester.pumpWidget(MaterialApp(
          builder: (_, child) =>
              CrossAmpFeatureScope(mobile: false, child: child!),
          home: MainWindowPage(session: session)));
      await tester.pump();
      final adding = session.command('files');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(session.shaded, isFalse);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await adding;
      expect(session.shaded, isTrue);
      expect(owner.additions, isEmpty);
      expect(picker.filesOpened, 0);
      await tester.pumpWidget(const SizedBox());
    } finally {
      session.dispose();
      owner.dispose();
    }
  });
}
