// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:convert';
import 'dart:io';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';
import 'services/player_controller.dart';
import 'services/player_session.dart';
import 'services/android_runtime.dart';
import 'services/app_storage.dart';
import 'src/rust/frb_generated.dart';
import 'ui/main_window.dart';
import 'ui/crossamp_theme.dart';
import 'ui/feature_chrome.dart';
import 'ui/mobile/mobile_navigation_shell.dart';

PlayerSession? activeSession;

// A release child isolate can reach Dart before desktop_multi_window has
// registered its native channels. Debug builds are slow enough to hide this race.
Future<WindowController> currentWindowWhenReady() async {
  for (var attempt = 0;; attempt++) {
    try {
      return await WindowController.fromCurrentEngine();
    } on MissingPluginException {
      if (attempt >= 99) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

Future<void> main([List<String> arguments = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  WindowController? window;
  var kind = 'main', rootId = '';
  if (desktop) {
    window = await currentWindowWhenReady();
    if (window.arguments.isNotEmpty) {
      final args = jsonDecode(window.arguments) as Map<String, dynamic>;
      kind = args['kind'] as String? ?? 'main';
      rootId = args['rootId'] as String? ?? '';
    }
    if (kind == 'main') rootId = window.windowId;
    await windowManager.ensureInitialized();
    final auxiliary = PlayerSession.auxiliaryKinds.contains(kind);
    final size = auxiliary
        ? const Size(550, 460)
        : Size(275, kind == 'playlist' ? 232 : 116);
    await windowManager.waitUntilReadyToShow(
        WindowOptions(
            size: size,
            minimumSize: size,
            center: kind == 'main',
            backgroundColor: Colors.black,
            skipTaskbar: kind != 'main',
            titleBarStyle: TitleBarStyle.hidden,
            windowButtonVisibility: false), () async {
      await windowManager.setAsFrameless();
      // window_manager only implements shadow control on macOS and Windows.
      if (!Platform.isLinux) await windowManager.setHasShadow(false);
      if (!Platform.isLinux) await windowManager.setResizable(false);
      await windowManager.setMaximizable(false);
      await windowManager.setPreventClose(true);
      await windowManager
          .setTitle('CrossAmp${kind == 'main' ? '' : ' - $kind'}');
      if (kind == 'main') {
        await windowManager.show();
      }
    });
  }
  try {
    if (Platform.isAndroid) await AndroidRuntime.initialize();
    await RustLib.init();
    PlayerController? owner;
    if (kind == 'main') {
      const testSupport = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
      final explicitDirectory =
          explicitPlayerDirectory(arguments, windows: Platform.isWindows);
      final directory = testSupport.isEmpty
          ? explicitDirectory ??
              await playerSupportDirectory(
                  Platform.isLinux
                      ? linuxPlayerDirectory(Platform.environment)
                      : await getApplicationSupportDirectory(),
                  legacyWindows: Platform.isWindows &&
                          Platform.environment['APPDATA'] != null
                      ? Directory(p.join(Platform.environment['APPDATA']!,
                          'com.example', 'cross_amp'))
                      : null)
          : Directory(testSupport);
      await directory.create(recursive: true);
      owner = PlayerController(
          backend:
              Platform.isAndroid ? AndroidAudioBackend() : NativeAudioBackend(),
          storage: File(p.join(directory.path, 'player.json')));
    }
    final session =
        PlayerSession(kind: kind, window: window, rootId: rootId, owner: owner);
    activeSession = session;
    runApp(CrossAmpApp(session: session));
  } catch (e) {
    runApp(MaterialApp(
        home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
                child: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('CrossAmp could not start:\n$e',
                  style: const TextStyle(color: Colors.white, fontSize: 11)),
              TextButton(
                  onPressed: () async {
                    if (desktop) await windowManager.destroy();
                  },
                  child: const Text('Close'))
            ]))))));
  }
}

class CrossAmpApp extends StatefulWidget {
  const CrossAmpApp({super.key, required this.session});
  final PlayerSession session;
  @override
  State<CrossAmpApp> createState() => _CrossAmpAppState();
}

class _CrossAmpAppState extends State<CrossAmpApp> {
  final _mobileNavigation = MobileNavigationController();
  PlayerSession get session => widget.session;

  @override
  void dispose() {
    _mobileNavigation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'CrossAmp',
      theme: CrossAmpTheme.material,
      navigatorKey: session.desktop ? null : _mobileNavigation.navigatorKey,
      navigatorObservers:
          session.desktop ? const [] : [_mobileNavigation.observer],
      builder: (context, child) => AnimatedBuilder(
          animation: session,
          child: child,
          builder: (context, child) => CrossAmpFeatureScope(
                skin: session.skin,
                mobile: !session.desktop,
                scale: session.scale,
                onDrag: session.desktop ? windowManager.startDragging : null,
                child: session.desktop
                    ? child!
                    : MobileNavigationShell(
                        controller: _mobileNavigation, child: child!),
              )),
      home: MainWindowPage(
          session: session,
          mobileNavigation: session.desktop ? null : _mobileNavigation));
}
