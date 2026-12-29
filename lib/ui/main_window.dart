// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'package:contextual_menu/contextual_menu.dart' as menus;
import '../services/player_session.dart';
import '../services/player_controller.dart';
import 'skin/skin_panels.dart';
import 'skin/spectrum_analyzer.dart';
import 'skin/classic_auxiliary_panel.dart';
import 'feature_chrome.dart';
import 'crossamp_theme.dart';
import 'auxiliary_content.dart';
import 'mobile/mobile_player_menu.dart';
import 'about_page.dart';
import 'radio_center.dart';
import 'media_library_page.dart';
import 'queue_tools_page.dart';
import 'system_controls_page.dart';
import 'device_link_page.dart';
import 'desktop_feature_page.dart';
import 'karaoke/karaoke_page.dart';
import 'karaoke/karaoke_content.dart';
import 'karaoke/karaoke_presentation_controller.dart';
import 'mobile/mobile_route_guard.dart';
import 'mobile/mobile_skin_composition.dart';
import 'mobile/mobile_navigation_shell.dart';
import '../src/rust/api/player.dart' as native;

class MainWindowPage extends StatefulWidget {
  const MainWindowPage(
      {super.key, required this.session, this.mobileNavigation});
  final PlayerSession session;
  final MobileNavigationController? mobileNavigation;
  @override
  State<MainWindowPage> createState() => _MainWindowPageState();
}

class _MainWindowPageState extends State<MainWindowPage>
    with WidgetsBindingObserver {
  PlayerSession get s => widget.session;
  bool _messageOpen = false;
  bool _mobileVisualizationFullscreen = false;
  final _mobileRoutes = MobileRouteGuard();
  final _mobileKaraokePresentation = KaraokePresentationController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    s.onAddStream = _addStream;
    s.onChooseSource = _chooseSource;
    s.onChooseAddMode = _chooseAddMode;
    s.onShowMessage = _showError;
    s.onVisualizations = _visualizations;
    s.onAbout = _about;
    s.onRadioCenter = _radioCenter;
    s.onMediaLibrary = _mediaLibrary;
    s.onQueueTools = () => s.desktop
        ? s.showAuxiliary('queueTools')
        : _controlsRoute(QueueToolsPage(session: s));
    s.onSystemControls = () => s.desktop
        ? s.showAuxiliary('systemControls')
        : _controlsRoute(SystemControlsPage(session: s));
    s.onDeviceLink = () => s.desktop
        ? s.showAuxiliary('deviceLink')
        : _controlsRoute(DeviceLinkPage(session: s));
    if (!s.desktop) {
      s.onOpenMenu = _openMobileMenu;
      s.onShowMobileAuxiliary = _showMobileAuxiliary;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await s.start();
      } catch (e) {
        if (!mounted) return;
        s.owner?.reportError(e);
        s.skinError = 'Window startup failed: $e';
        debugPrint('CrossAmp window startup failed: $e');
        if (mounted) setState(() {});
      }
    });
  }

  Future<void> _command(String op, [Map<String, dynamic> args = const {}]) =>
      s.command(op, args);
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mobileKaraokePresentation.dispose();
    s.onAddStream = null;
    s.onChooseSource = null;
    s.onChooseAddMode = null;
    s.onShowMessage = null;
    s.onVisualizations = null;
    s.onAbout = null;
    s.onRadioCenter = null;
    s.onMediaLibrary = null;
    s.onQueueTools = null;
    s.onSystemControls = null;
    s.onDeviceLink = null;
    if (!s.desktop) {
      s.onOpenMenu = null;
      s.onShowMobileAuxiliary = null;
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!s.desktop) {
      s.owner?.setKaraokeForeground(state == AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(s.mediaLibrary?.refreshOnResume().catchError((Object error) {
        s.owner?.reportError(error);
      }));
    }
  }

  Future<void> _controlsRoute(Widget page) async {
    await _runMobileRoute(() => s.withReadableDialog(() async {
          if (!mounted) return;
          await _pushRoute<void>(MaterialPageRoute(builder: (_) => page));
        }));
  }

  Future<void> _mediaLibrary() async {
    if (s.desktop) return s.showAuxiliary('mediaLibrary');
    await _runMobileRoute(() async {
      final library = await s.ensureMediaLibrary();
      if (!mounted) return;
      await s.withReadableDialog(() async {
        if (!mounted) return;
        await _pushRoute<void>(MaterialPageRoute(
            builder: (_) => MediaLibraryPage(
                library: library,
                onAddSource: s.addLibrarySource,
                onQueue: s.queueLibraryTracks)));
      });
    });
  }

  Future<void> _visualizations() async {
    if (s.desktop) {
      await s.showAuxiliary('visualizationSettings');
    } else {
      await _showMobileAuxiliary('visualizationSettings');
    }
  }

  Future<T?> _runMobileRoute<T>(Future<T> Function() action) =>
      s.desktop ? action() : _mobileRoutes.run(action);

  Future<T?> _pushRoute<T>(ModalRoute<T> route) async {
    if (!mounted) return null;
    if (!s.desktop) return _mobileRoutes.push(context, route);
    final result = await Navigator.of(context).push(route);
    await route.completed;
    return result;
  }

  Future<void> _openMobileMenu() async {
    await _runMobileRoute(_openMobileMenuNow);
  }

  Future<void> _openMobileMenuNow(
      {menus.Menu? menu, String title = 'Player menu'}) async {
    if (!mounted) return;
    final selected = await s.withReadableDialog(() async {
      final route = MaterialPageRoute<menus.MenuItem>(
          builder: (_) =>
              MobilePlayerMenu(menu: menu ?? s.buildMenu(), title: title));
      return await _pushRoute(route);
    });
    if (mounted && selected != null) await _selectMenuItem(selected);
  }

  Future<void> _openMobileMoreAction(String action) =>
      _runMobileRoute(() async {
        switch (action) {
          case 'transitions':
            await _openMobileMenuNow(
                menu: s.buildTransitionMenu(),
                title: 'Transition between tracks');
          case 'skins':
            await _openMobileMenuNow(
                menu: s.buildAppearanceMenu(), title: 'Skins');
          case 'systemLogs':
            await s.showAuxiliary('systemLogs');
          case 'systemControls':
          case 'deviceLink':
          case 'about':
            await _command(action);
        }
      });

  Future<void> _about() async {
    if (s.desktop) return s.showAuxiliary('about');
    await _runMobileRoute(_aboutNow);
  }

  Future<void> _aboutNow() async {
    if (!mounted) return;
    await s.withReadableDialog(() async {
      final route = MaterialPageRoute<void>(
          builder: (_) => CrossAmpAboutPage(android: !s.desktop));
      await _pushRoute(route);
    });
  }

  Future<void> _radioCenter() async {
    if (s.desktop) return s.showAuxiliary('radioCenter');
    await _runMobileRoute(() async {
      final library = await s.ensureRadioLibrary();
      if (!mounted) return;
      await s.withReadableDialog(() async {
        if (!mounted) return;
        await _pushRoute<void>(MaterialPageRoute(
            builder: (_) => RadioCenterPage(
                library: library,
                player: s.owner!,
                onAdd: (station, mode) => _command('addRadio', {
                      'station': station.toJson(),
                      'addMode': mode.name,
                    }))));
      });
    });
  }

  Future<void> _showMobileAuxiliary(String panel) async {
    await _runMobileRoute(() => _showMobileAuxiliaryNow(panel));
  }

  Future<void> _hideMobilePanels() async {
    if (s.flag('eqVisible')) {
      await _command('hide', {'panel': 'equalizer'});
    }
    if (s.flag('playlistVisible')) {
      await _command('hide', {'panel': 'playlist'});
    }
  }

  Future<void> _showMobileAuxiliaryNow(String panel) async {
    if (!mounted) return;
    if (panel == 'karaoke' || panel == 'karaokeStage') {
      // The original player menu enters here without the toolbar's panel
      // selection step. Keep the shared skin flags consistent on every entry.
      await _hideMobilePanels();
      if (!mounted) return;
      await s.setMobileKaraokeVisible(true);
      await s.withReadableDialog(() async {
        if (mounted) {
          final fullscreen = panel == 'karaokeStage';
          bool? requestFullscreen;
          try {
            if (fullscreen) {
              await SystemChrome.setPreferredOrientations([
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight
              ]);
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.immersiveSticky);
            }
            if (!mounted) return;
            requestFullscreen = await _pushRoute<bool>(MaterialPageRoute(
                settings: fullscreen
                    ? const RouteSettings(
                        name: MobileNavigationController.fullscreenRouteName)
                    : null,
                builder: (routeContext) => KaraokePage(
                    session: s,
                    stageOnly: fullscreen,
                    initialFullscreen: fullscreen,
                    manageMobileFullscreenPolicy: !fullscreen,
                    presentationController: _mobileKaraokePresentation,
                    onRequestMobileFullscreen: fullscreen
                        ? null
                        : () async {
                            Navigator.of(routeContext).pop(true);
                          })));
          } finally {
            if (fullscreen) {
              await SystemChrome.setPreferredOrientations([]);
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.edgeToEdge);
            }
          }
          if (mounted && requestFullscreen == true) {
            await s.karaokeAction('vocal', {'op': 'disable'});
            await _showMobileAuxiliaryNow('karaokeStage');
          }
        }
      });
      return;
    }
    await s.withReadableDialog(() async {
      if (!mounted) return;
      await _pushRoute<void>(MaterialPageRoute(
          builder: (_) => CrossAmpPage(
              automaticallyImplyLeading: false,
              title: panel == 'systemLogs'
                  ? 'System logs'
                  : 'Visualization settings',
              body: SafeArea(
                  child: AnimatedBuilder(
                      animation: s,
                      builder: (context, _) => panel == 'systemLogs'
                          ? SystemLogsContent(
                              skin: s.skin,
                              entries: s.logEntries,
                              onClear: () => _command('clearLogs'))
                          : VisualizationSettingsContent(
                              mobile: true,
                              skin: s.skin,
                              snapshot: s.visualizationSnapshot,
                              onCommand: s.visualizationAction))))));
    });
  }

  Widget _mobileVisualization(BuildContext context) {
    final snapshot = s.visualizationSnapshot;
    final state = snapshot['state'] as Map? ?? const {};
    final texture = state['textureId'];
    return LayoutBuilder(builder: (context, constraints) {
      final pixelRatio = MediaQuery.devicePixelRatioOf(context);
      // A covered player route must not overwrite the fullscreen viewport.
      if (ModalRoute.of(context)?.isCurrent ?? true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            s.setMobileVisualizationViewport(
                Size(constraints.maxWidth, constraints.maxHeight), pixelRatio);
          }
        });
      }
      if (snapshot['opened'] == true &&
          state['ready'] == true &&
          state['running'] == true &&
          texture is int &&
          texture >= 0) {
        return ColoredBox(
            color: Colors.black,
            child:
                Texture(textureId: texture, filterQuality: FilterQuality.none));
      }
      return ColoredBox(
          color: Colors.black,
          child: Center(
              child: Text(
                  snapshot['error'] as String? ??
                      state['error'] as String? ??
                      'Starting visualization…',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent))));
    });
  }

  bool get _mobileVisualizationReady {
    final snapshot = s.visualizationSnapshot;
    final state = snapshot['state'] as Map? ?? const {};
    final texture = state['textureId'];
    return snapshot['opened'] == true &&
        state['ready'] == true &&
        state['running'] == true &&
        texture is int &&
        texture >= 0;
  }

  Widget _mobile(String? error, String? transitionNotice, Object? revision) =>
      RepaintBoundary(
          key: s.captureKey,
          child: MobileSkinComposition(
              navigationController: widget.mobileNavigation,
              showNavigation: widget.mobileNavigation == null,
              routeGuard: _mobileRoutes,
              animation: s,
              playerBuilder: (_) => _main(),
              equalizerBuilder: (_) => _equalizer(),
              playlistBuilder: (_) => _playlist(),
              visualizationBuilder: _mobileVisualization,
              karaokeBuilder: (_) => KaraokeContent(
                  snapshot: s.karaokeStageSnapshot,
                  onCommand: s.karaokeAction,
                  onTransportCommand: s.command,
                  stageOnly: true,
                  compactStage: true,
                  useMainPlayerTransport: true,
                  presentationController: _mobileKaraokePresentation,
                  onPresentation: const bool.fromEnvironment('CROSSAMP_TEST')
                      ? (value) => unawaited(s.recordKaraokePresentation(value))
                      : null,
                  onFullscreen: () => _showMobileAuxiliary('karaokeStage')),
              karaokeVisible: s.mobileKaraokeVisible,
              onKaraokeVisibility: s.setMobileKaraokeVisible,
              onKaraokeSettings: () => s.showAuxiliary('karaoke'),
              onKaraokeFullscreen: () => _showMobileAuxiliary('karaokeStage'),
              onMoreAction: _openMobileMoreAction,
              visualizationReady: _mobileVisualizationReady,
              eqVisible: s.flag('eqVisible'),
              playlistVisible: s.flag('playlistVisible'),
              shaded: s.shaded,
              loadingSkin: s.loadingSkin,
              error: error,
              transitionNotice: transitionNotice,
              onOpenMenu: s.openMenu,
              onToggleEqualizer: () => _command('equalizer'),
              onTogglePlaylist: () => _command('playlist'),
              onHidePanels: _hideMobilePanels,
              onOpenVisualization: () async {
                if (!_mobileVisualizationReady) {
                  await s.visualizationAction('open', const {});
                }
              },
              onVisualizationSettings: _visualizations,
              onVisualizationVisibility: s.setMobileVisualizationVisible,
              onVisualizationFullscreen: (fullscreen) async {
                if (_mobileVisualizationFullscreen != fullscreen) {
                  await s.visualizationAction('fullscreen', const {});
                  _mobileVisualizationFullscreen = fullscreen;
                }
              },
              onShowError: () => _showError(error ?? transitionNotice ?? ''),
              onDismissError: () {
                s.skinError = null;
                _command('dismiss');
                setState(() {});
              },
              onDismissTransition: () =>
                  _command('dismissTransitionNotice', {'revision': revision})));

  Future<void> _chooseSource() async {
    await _runMobileRoute(_chooseSourceNow);
  }

  Future<void> _selectMenuItem(menus.MenuItem item) async {
    final callback = item.onClick;
    if (callback == null) return;
    if (s.desktop) {
      callback(item);
      return;
    }
    // The plugin types callbacks as void, but our commands return Futures.
    // Await that runtime result so a menu-to-dialog handoff keeps its lease.
    final result = Function.apply(callback, [item]);
    if (result is Future) await result;
  }

  Future<void> _chooseSourceNow() async {
    final actions = s.buildSourceMenu().items!;
    final selected = await s.withReadableDialog(() async {
      final route = DialogRoute<int>(
          context: context,
          builder: (context) =>
              CrossAmpSimpleDialog(title: const Text('Open media'), children: [
                for (var i = 0; i < actions.length; i++)
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, i),
                      child: Text(actions[i].label!)),
              ]));
      return await _pushRoute(route);
    });
    if (!mounted || selected == null) return;
    final action = actions[selected];
    await _selectMenuItem(action);
  }

  Future<SourceAddMode?> _chooseAddMode() =>
      _runMobileRoute<SourceAddMode?>(_chooseAddModeNow);

  Future<SourceAddMode?> _chooseAddModeNow() async {
    final restoreShade = s.shaded;
    try {
      if (restoreShade) await s.toggleShade();
      if (!mounted) return null;
      return await s.withReadableDialog(() async {
        final route = DialogRoute<SourceAddMode>(
            context: context,
            builder: (_) => SourceAddModeDialog(mobile: !s.desktop));
        return await _pushRoute(route);
      });
    } finally {
      if (restoreShade && mounted && !s.shaded) await s.toggleShade();
    }
  }

  Future<void> _addStream(SourceAddMode mode) async {
    await _runMobileRoute(() => _addStreamNow(mode));
  }

  Future<void> _addStreamNow(SourceAddMode mode) async {
    final restoreShade = s.shaded;
    MediaSource? source;
    try {
      if (restoreShade) await s.toggleShade();
      if (!mounted) return;
      await s.withReadableDialog(() async {
        if (!mounted) return;
        final route = DialogRoute<MediaSource>(
            context: context,
            builder: (_) => AddStreamDialog(
                mobile: !s.desktop, onErrorDetails: _showError));
        source = await _pushRoute(route);
      });
    } finally {
      if (restoreShade && mounted && !s.shaded) await s.toggleShade();
    }
    final selected = source;
    if (!mounted || selected == null) return;
    await _command('addStream', {
      'url': selected.locator,
      'kind': selected.kind.name,
      'addMode': mode.name,
    });
  }

  Widget _main() => ClassicMainPanel(
      skin: s.skin,
      transitionStatus: s.transitionStatus,
      visualizer: SpectrumAnalyzer(
        active:
            !s.controlling && s.playback.status == 'playing' && !s.minimized,
        readBands: native.visualizerGetBands,
        colors: s.skin?.visualizerColors ?? const [],
      ),
      title: s.controlling
          ? "${s.flag('remoteOffline') ? 'OFFLINE' : 'REMOTE'} · ${s.data['remoteName']} · ${s.playback.title}"
          : s.data['radioConnectionState'] != null &&
                  s.data['radioConnectionState'] != 'Connected'
              ? '${s.data['radioConnectionState']} · ${s.playback.title}'
              : s.shaded &&
                      (s.data['visibleTransitionNotice'] as String?)
                              ?.isNotEmpty ==
                          true
                  ? '${s.data['visibleTransitionNotice']} • ${s.playback.title}'
                  : s.playback.title.isEmpty
                      ? 'CrossAmp - Open audio or add a stream'
                      : s.playback.title,
      position: Duration(milliseconds: s.playback.positionMs),
      duration: Duration(milliseconds: s.playback.durationMs),
      seekIdentity: s.playback.path,
      live: s.currentTrack?.source.isLive ?? false,
      playback: s.playback.status,
      volume: s.playback.volume,
      balance: s.playback.balance,
      sampleRate: s.playback.sampleRate,
      channels: s.playback.channels,
      bitrateKbps: s.playback.bitrateKbps,
      onBalanceChanged: (v) => _command('balance', {'value': v}),
      eqVisible: s.flag('eqVisible'),
      playlistVisible: s.flag('playlistVisible'),
      shaded: s.shaded,
      remaining: s.remaining,
      shuffle: s.flag('shuffle'),
      repeat: s.flag('repeat'),
      onPlay: () => _command('play'),
      onPause: () => _command('pause'),
      onStop: () => _command('stop'),
      onPrevious: () => _command('previous'),
      onNext: () => _command('next'),
      onOpenSources: () => _command('sources'),
      onToggleEq: () => _command('equalizer'),
      onTogglePlaylist: () => _command('playlist'),
      onToggleShuffle: () => _command('shuffle'),
      onToggleRepeat: () => _command('repeat'),
      onOpenMenu: s.openMenu,
      onMinimize: () {
        if (s.desktop) windowManager.minimize();
      },
      onClose: s.close,
      onToggleShade: s.toggleShade,
      onToggleTime: () {
        setState(() => s.remaining = !s.remaining);
      },
      onDrag: s.drag,
      onVolumeChanged: (v) => _command('volume', {'value': v}),
      onSeek: (v) => _command('seek', {'ms': v.inMilliseconds}));
  Widget _equalizer() => ClassicEqualizerPanel(
      skin: s.skin,
      bands: (s.data['bands'] as List? ?? List.filled(10, 0))
          .map((e) => (e as num).toDouble())
          .toList(),
      preamp: (s.data['preamp'] as num?)?.toDouble() ?? 0,
      enabled: s.flag('eqEnabled'),
      presets: s.eqPresetNames,
      activePreset: s.activeEqPreset,
      shaded: s.shaded,
      onDrag: s.drag,
      onClose: () => _command('hide', {'panel': 'equalizer'}),
      onToggleShade: s.toggleShade,
      onReset: () => _command('eq', {'reset': true}),
      onEnabledChanged: (v) => _command('eq', {'enabled': v}),
      onPreampChanged: (v) => _command('eq', {'preamp': v}),
      onBandChanged: (i, v) => _command('eq', {'band': i, 'gain': v}),
      onApplyPreset: (name) => _command('eqPresetApply', {'name': name}),
      onSavePreset: (name, overwrite) =>
          _command('eqPresetSave', {'name': name, 'overwrite': overwrite}),
      onDeletePreset: (name) => _command('eqPresetDelete', {'name': name}));
  Widget _playlist() {
    final rendered = s.tracks;
    return ClassicPlaylistPanel(
        skin: s.skin,
        entries: rendered
            .map((t) => PlaylistEntryView(
                id: t.path,
                title: t.source.isLive
                    ? '${t.displayTitle} • LIVE'
                    : t.displayTitle,
                duration: t.durationMs > 0
                    ? Duration(milliseconds: t.durationMs)
                    : null))
            .toList(),
        currentIndex: s.currentIndex,
        shaded: s.shaded,
        onDrag: s.drag,
        onClose: () => _command('hide', {'panel': 'playlist'}),
        onToggleShade: s.toggleShade,
        onAddFiles: () => _command('files'),
        onAddFolder: () => _command('folder'),
        onAddStream: () => _command('stream'),
        onClear: () => _command('clear'),
        onPlayIndex: (i) => _command('playIndex',
            {'index': i, if (s.controlling) 'path': rendered[i].path}),
        onRemoveIndex: (i) => _command('remove', {'index': i}),
        onRemoveIndices: (indices) => _command('removeIndices', {
              'indices': indices,
              'paths': [for (final i in indices) rendered[i].path],
            }),
        onResizeStart: s.desktop ? s.beginPlaylistResize : null,
        onResizeUpdate: s.desktop ? s.updatePlaylistResize : null,
        onResizeEnd: s.desktop ? s.endPlaylistResize : null,
        onLoadPlaylist: () => _command('loadPlaylist'),
        onSavePlaylist: () => _command('savePlaylist'),
        onReorder: (o, n) => _command('reorder', {'old': o, 'new': n}));
  }

  Widget _auxiliary() {
    if (const {
      'radioCenter',
      'mediaLibrary',
      'queueTools',
      'systemControls',
      'deviceLink',
      'about'
    }.contains(s.kind)) {
      // Child ready handshake precedes feature-local RPC initialization.
      if (!s.started) return const SizedBox.shrink();
      return DesktopFeaturePage(session: s);
    }
    if (s.kind == 'karaoke' || s.kind == 'karaokeStage') {
      return KaraokePage(session: s, stageOnly: s.kind == 'karaokeStage');
    }
    final v = s.visualizationSnapshot;
    final renderer = s.kind == 'visualization';
    Future<void> action(String op, [Map<String, dynamic> args = const {}]) =>
        s.visualizationAction(op, args);
    return ClassicAuxiliaryPanel(
      title: renderer
          ? 'VISUALIZATION'
          : s.kind == 'systemLogs'
              ? 'SYSTEM LOGS'
              : 'VISUALIZATION SETTINGS',
      skin: s.skin,
      scale: s.scale,
      onDrag: () => windowManager.startDragging(),
      onClose: () => s.close(),
      onResizeStart: (p) => s.beginAuxiliaryResize(p),
      onResizeUpdate: (p) => s.updateAuxiliaryResize(p),
      onResizeEnd: () => s.endAuxiliaryResize(),
      footerHeight: 20,
      footer: renderer
          ? TextButtonTheme(
              data: TextButtonThemeData(
                  style: TextButton.styleFrom(
                      foregroundColor:
                          s.skin?.playlistNormal ?? CrossAmpTheme.accent,
                      textStyle: const TextStyle(fontSize: 11),
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap)),
              child: DefaultTextStyle(
                  style: TextStyle(
                      fontSize: 11,
                      color: s.skin?.playlistNormal ?? CrossAmpTheme.accent),
                  child: Row(children: [
                    TextButton(
                        onPressed: () =>
                            action(v['opened'] == true ? 'fullscreen' : 'open'),
                        child: Text(
                            v['opened'] == true ? 'Fullscreen' : 'Restart')),
                    TextButton(
                        onPressed: () => action('next', {'previous': true}),
                        child: const Text('◀')),
                    TextButton(
                        onPressed: () => action('next'),
                        child: const Text('▶')),
                    TextButton(
                        onPressed: () => _command('visualizationSettings'),
                        child: const Text('Settings')),
                  ])))
          : null,
      child: renderer
          ? ColoredBox(
              color: Colors.black,
              child: Center(
                  child: Text(
                      v['opened'] == true
                          ? ''
                          : v['error'] as String? ?? 'Starting visualization…',
                      style: const TextStyle(
                          fontSize: 13, color: Colors.orangeAccent))))
          : s.kind == 'systemLogs'
              ? SystemLogsContent(
                  skin: s.skin,
                  entries: s.logEntries,
                  onClear: () => _command('clearLogs'))
              : VisualizationSettingsContent(
                  skin: s.skin, snapshot: v, onCommand: action),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        if (s.auxiliary) {
          return Scaffold(
              backgroundColor: Colors.black,
              body: RepaintBoundary(key: s.captureKey, child: _auxiliary()));
        }
        final error = s.skinError ?? s.data['error'] as String?;
        final transitionNotice = s.data['visibleTransitionNotice'] as String?;
        final noticeRevision = s.data['transitionNoticeRevision'];
        final panel = s.kind == 'equalizer'
            ? _equalizer()
            : s.kind == 'playlist'
                ? _playlist()
                : _main();
        final surface = Stack(children: [
          Positioned.fill(
              child: RepaintBoundary(
                  key: s.captureKey,
                  child: SizedBox.expand(
                      child: LayoutBuilder(builder: (context, constraints) {
                    final resizingPlaylist = s.kind == 'playlist' && !s.shaded;
                    final logicalWidth = resizingPlaylist
                        ? constraints.maxWidth / s.scale
                        : s.logicalSize.width;
                    final logicalHeight = resizingPlaylist
                        ? constraints.maxHeight / s.scale
                        : s.logicalSize.height;
                    return FittedBox(
                        fit: BoxFit.fill,
                        child: SizedBox(
                            width: logicalWidth,
                            height: logicalHeight,
                            child: panel));
                  })))),
          if (s.loadingSkin)
            Positioned(
                left: 3,
                right: s.kind == 'playlist' && !s.shaded ? 19 * s.scale : 3,
                bottom: 0,
                child: const LinearProgressIndicator(minHeight: 2)),
          if (error == null &&
              !s.shaded &&
              transitionNotice?.isNotEmpty == true)
            Positioned(
                left: 2,
                right: s.kind == 'playlist' && !s.shaded ? 19 * s.scale : 2,
                bottom: 0,
                child: Material(
                    color: const Color(0xff343414),
                    child: Tooltip(
                        message: '$transitionNotice\n'
                            'Click to dismiss. See the player menu for details.',
                        child: InkWell(
                            key: const Key('dismiss-transition-notice'),
                            onTap: () => _command('dismissTransitionNotice', {
                                  'revision': noticeRevision,
                                }),
                            child: const Padding(
                                padding: EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 1),
                                child: Row(children: [
                                  Expanded(
                                      child: Text(
                                          'Original transition · dismiss',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize: 10,
                                              color: Colors.amber))),
                                  Text('×',
                                      style: TextStyle(
                                          fontSize: 12, color: Colors.amber)),
                                ])))))),
          if (error != null)
            Positioned(
                left: 2,
                right: s.kind == 'playlist' && !s.shaded ? 19 * s.scale : 2,
                bottom: 0,
                child: Material(
                    color: const Color(0xff651b19),
                    child: Row(children: [
                      Expanded(
                          child: InkWell(
                              onTap: () => _showError(error),
                              child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 1),
                                  child: Text('Error · details',
                                      style: TextStyle(
                                          fontSize: 10,
                                          color: Colors.white))))),
                      InkWell(
                          key: const Key('dismiss-error'),
                          onTap: () {
                            s.skinError = null;
                            _command('dismiss');
                            setState(() {});
                          },
                          child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8),
                              child:
                                  Text('×', style: TextStyle(fontSize: 12)))),
                    ])))
        ]);
        return Material(
            color: Colors.black,
            child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.keyO, control: true):
                      () => _command('files'),
                  const SingleActivator(LogicalKeyboardKey.keyJ, control: true):
                      () => _command('queueTools'),
                  const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                      () => _command('skin'),
                  const SingleActivator(LogicalKeyboardKey.keyE, control: true):
                      () => _command('equalizer'),
                  const SingleActivator(LogicalKeyboardKey.keyL, control: true):
                      () => _command('playlist'),
                  if (s.visualizations != null && s.desktop)
                    const SingleActivator(LogicalKeyboardKey.keyV,
                        control: true,
                        shift: true): () => _command('visualization'),
                  const SingleActivator(LogicalKeyboardKey.space): () =>
                      _command(
                          s.playback.status == 'playing' ? 'pause' : 'play'),
                },
                child: Focus(
                    autofocus: true,
                    child: GestureDetector(
                        onSecondaryTap: s.openMenu,
                        child: s.desktop
                            ? surface
                            : _mobile(
                                error, transitionNotice, noticeRevision)))));
      });
  Future<void> _showError(String error) async {
    if (!mounted) return;
    if (s.desktop) {
      await s.showSystemMessage(error);
      if (mounted) {
        if (s.skinError == error) s.skinError = null;
        if (s.data['error'] == error) await _command('dismiss');
        setState(() {});
      }
      return;
    }
    await _runMobileRoute(() => _showMobileError(error));
  }

  Future<void> _showMobileError(String error) async {
    if (_messageOpen) return;
    _messageOpen = true;
    try {
      await s.withReadableDialog(() async {
        if (!mounted) return;
        final route = DialogRoute<void>(
            context: context,
            builder: (context) => MessageDetailsDialog(message: error));
        await _pushRoute(route);
      });
    } finally {
      _messageOpen = false;
    }
    if (mounted) {
      if (s.skinError == error) s.skinError = null;
      if (s.data['error'] == error) await _command('dismiss');
      setState(() {});
    }
  }
}

class MessageDetailsDialog extends StatelessWidget {
  const MessageDetailsDialog({super.key, required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => CrossAmpDialog(
          title: const Text('Message details'),
          insetPadding: const EdgeInsets.all(12),
          content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                  child: SelectableText(message,
                      style: const TextStyle(fontSize: 14)))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'))
          ]);
}

class SourceAddModeDialog extends StatelessWidget {
  const SourceAddModeDialog({super.key, this.mobile = false});
  final bool mobile;

  @override
  Widget build(BuildContext context) {
    if (mobile && MediaQuery.sizeOf(context).height >= 240) {
      return CrossAmpSimpleDialog(title: const Text('Add mode'), children: [
        for (final mode in SourceAddMode.values)
          SimpleDialogOption(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              onPressed: () => Navigator.pop(context, mode),
              child: Text(mode.label)),
        SimpleDialogOption(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
      ]);
    }
    return CrossAmpDialogFrame(
        title: 'Add mode',
        maxWidth: 320,
        insetPadding: const EdgeInsets.all(4),
        child: SingleChildScrollView(
            child: SizedBox(
                width: 267,
                child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      for (var offset = 0;
                          offset < SourceAddMode.values.length;
                          offset += 2)
                        Row(children: [
                          for (final mode
                              in SourceAddMode.values.skip(offset).take(2))
                            Expanded(
                                child: SizedBox(
                                    height: 22,
                                    width: double.infinity,
                                    child: TextButton(
                                        style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 4),
                                            minimumSize: Size.zero,
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                            textStyle:
                                                const TextStyle(fontSize: 11)),
                                        onPressed: () =>
                                            Navigator.pop(context, mode),
                                        child: Text(mode.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis)))),
                        ]),
                      SizedBox(
                          height: 22,
                          child: Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                  style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 4),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      textStyle: const TextStyle(fontSize: 11)),
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Cancel')))),
                    ])))));
  }
}

class AddStreamDialog extends StatefulWidget {
  const AddStreamDialog({super.key, this.onErrorDetails, this.mobile = false});
  final ValueChanged<String>? onErrorDetails;
  final bool mobile;
  @override
  State<AddStreamDialog> createState() => _AddStreamDialogState();
}

class _AddStreamDialogState extends State<AddStreamDialog> {
  final _url = TextEditingController();
  SourceKind _kind = SourceKind.liveStream;
  String? _error;
  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final source = MediaSource.remote(_url.text, kind: _kind);
      Navigator.of(context).pop(source);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mobile && MediaQuery.sizeOf(context).height >= 240) {
      return CrossAmpDialog(
          title: const Text('Add stream'),
          scrollable: true,
          content: SizedBox(
              width: 480,
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                        controller: _url,
                        autofocus: true,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: InputDecoration(
                            labelText: 'HTTP(S) or icy:// URL',
                            errorText: _error,
                            errorMaxLines: 4),
                        onSubmitted: (_) => _submit()),
                    const SizedBox(height: 12),
                    for (final kind in SourceKind.values)
                      if (kind == SourceKind.liveStream ||
                          kind == SourceKind.httpMedia)
                        Semantics(
                            checked: _kind == kind,
                            inMutuallyExclusiveGroup: true,
                            child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(_kind == kind
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked),
                                title: Text(kind == SourceKind.liveStream
                                    ? 'Live radio / HLS'
                                    : 'HTTP media file'),
                                onTap: () {
                                  FocusScope.of(context).unfocus();
                                  setState(() => _kind = kind);
                                })),
                    if (_error != null && widget.onErrorDetails != null)
                      TextButton(
                          onPressed: () => widget.onErrorDetails!(_error!),
                          child: const Text('Error details')),
                  ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(onPressed: _submit, child: const Text('Add stream')),
          ]);
    }
    return CrossAmpDialogFrame(
        title: 'Add stream…',
        maxWidth: 360,
        insetPadding: const EdgeInsets.all(4),
        child: SingleChildScrollView(
            child: SizedBox(
                width: 267,
                child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                              height: 27,
                              child: TextField(
                                  controller: _url,
                                  autofocus: true,
                                  style: const TextStyle(fontSize: 11),
                                  decoration: const InputDecoration(
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(
                                          horizontal: 4, vertical: 5),
                                      hintText: 'HTTP(S) or icy:// URL'),
                                  onSubmitted: (_) => _submit())),
                          SizedBox(
                              height: 12,
                              child: Tooltip(
                                  message: _error ?? '',
                                  child: InkWell(
                                      onTap: _error == null ||
                                              widget.onErrorDetails == null
                                          ? null
                                          : () =>
                                              widget.onErrorDetails!(_error!),
                                      child: Text(
                                          _error == null
                                              ? ''
                                              : widget.onErrorDetails == null
                                                  ? _error!
                                                  : 'Invalid URL · details',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 9,
                                              height: 1.1,
                                              color: Colors.red))))),
                          SizedBox(
                              height: 24,
                              width: double.infinity,
                              child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: ToggleButtons(
                                      constraints: const BoxConstraints(
                                          minHeight: 20, minWidth: 110),
                                      textStyle: const TextStyle(fontSize: 11),
                                      isSelected: [
                                        _kind == SourceKind.liveStream,
                                        _kind == SourceKind.httpMedia
                                      ],
                                      onPressed: (index) => setState(() =>
                                          _kind = index == 0
                                              ? SourceKind.liveStream
                                              : SourceKind.httpMedia),
                                      children: const [
                                        Text('Live radio / HLS'),
                                        Text('HTTP media file')
                                      ]))),
                          SizedBox(
                              height: 24,
                              child: Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    TextButton(
                                        style: TextButton.styleFrom(
                                            minimumSize: const Size(0, 24),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6),
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                            textStyle:
                                                const TextStyle(fontSize: 11)),
                                        onPressed: () => Navigator.pop(context),
                                        child: const Text('Cancel')),
                                    TextButton(
                                        style: TextButton.styleFrom(
                                            minimumSize: const Size(0, 24),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6),
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                            textStyle:
                                                const TextStyle(fontSize: 11)),
                                        onPressed: _submit,
                                        child: const Text('Add stream')),
                                  ])),
                        ])))));
  }
}
