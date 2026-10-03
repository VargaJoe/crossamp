import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import '../services/player_session.dart';
import '../services/player_controller.dart';
import 'skin/skin_panels.dart';
import 'skin/spectrum_analyzer.dart';
import '../src/rust/api/player.dart' as native;

class MainWindowPage extends StatefulWidget {
  const MainWindowPage({super.key, required this.session});
  final PlayerSession session;
  @override
  State<MainWindowPage> createState() => _MainWindowPageState();
}

class _MainWindowPageState extends State<MainWindowPage> {
  PlayerSession get s => widget.session;
  @override
  void initState() {
    super.initState();
    s.onAddStream = _addStream;
    s.onChooseSource = _chooseSource;
    s.onChooseAddMode = _chooseAddMode;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await s.start();
      } catch (e) {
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
    s.onAddStream = null;
    s.onChooseSource = null;
    s.onChooseAddMode = null;
    super.dispose();
  }

  Future<void> _chooseSource() async {
    final actions = s.buildSourceMenu().items!;
    final selected = await showDialog<int>(
        context: context,
        builder: (context) =>
            SimpleDialog(title: const Text('Open media'), children: [
              for (var i = 0; i < actions.length; i++)
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, i),
                    child: Text(actions[i].label!)),
            ]));
    if (!mounted || selected == null) return;
    final action = actions[selected];
    action.onClick!(action);
  }

  Future<SourceAddMode?> _chooseAddMode() async {
    final restoreShade = s.shaded;
    try {
      if (restoreShade) await s.toggleShade();
      if (!mounted) return null;
      final route = DialogRoute<SourceAddMode>(
          context: context, builder: (_) => const SourceAddModeDialog());
      final mode = await Navigator.of(context).push(route);
      await route.completed;
      return mode;
    } finally {
      if (restoreShade && mounted && !s.shaded) await s.toggleShade();
    }
  }

  Future<void> _addStream(SourceAddMode mode) async {
    final restoreShade = s.shaded;
    MediaSource? source;
    try {
      if (restoreShade) await s.toggleShade();
      if (!mounted) return;
      final route = DialogRoute<MediaSource>(
          context: context, builder: (_) => const AddStreamDialog());
      source = await Navigator.of(context).push(route);
      // The pop result arrives before the closing animation finishes. Keep the
      // full window until the dialog route is gone, then restore its shade.
      await route.completed;
    } finally {
      if (restoreShade && mounted && !s.shaded) await s.toggleShade();
    }
    if (!mounted || source == null) return;
    await _command('addStream', {
      'url': source.locator,
      'kind': source.kind.name,
      'addMode': mode.name,
    });
  }

  Widget _main() => ClassicMainPanel(
      skin: s.skin,
      transitionStatus: s.transitionStatus,
      visualizer: SpectrumAnalyzer(
        active: s.playback.status == 'playing' && !s.minimized,
        readBands: native.visualizerGetBands,
        colors: s.skin?.visualizerColors ?? const [],
      ),
      title: s.shaded && s.playback.transitionNotice?.isNotEmpty == true
          ? '${s.playback.transitionNotice} • ${s.playback.title}'
          : s.playback.title.isEmpty
              ? 'CrossAmp - Open audio or add a stream'
              : s.playback.title,
      position: Duration(milliseconds: s.playback.positionMs),
      duration: Duration(milliseconds: s.playback.durationMs),
      live: s.currentTrack?.source.isLive ?? false,
      playback: s.playback.status,
      volume: s.playback.volume,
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
  Widget _playlist() => ClassicPlaylistPanel(
      skin: s.skin,
      entries: s.tracks
          .map((t) => PlaylistEntryView(
              title:
                  t.source.isLive ? '${t.displayTitle} • LIVE' : t.displayTitle,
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
      onPlayIndex: (i) => _command('playIndex', {'index': i}),
      onRemoveIndex: (i) => _command('remove', {'index': i}),
      onReorder: (o, n) => _command('reorder', {'old': o, 'new': n}));
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final error = s.skinError ?? s.data['error'] as String?;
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
                    final logicalHeight = s.kind == 'playlist' && !s.shaded
                        ? constraints.maxHeight / s.scale
                        : s.logicalSize.height;
                    return FittedBox(
                        fit: BoxFit.fill,
                        child: SizedBox(
                            width: s.logicalSize.width,
                            height: logicalHeight,
                            child: panel));
                  })))),
          if (s.loadingSkin)
            const Positioned(
                left: 3,
                right: 3,
                bottom: 0,
                child: LinearProgressIndicator(minHeight: 2)),
          if (error == null &&
              !s.shaded &&
              s.playback.transitionNotice?.isNotEmpty == true)
            Positioned(
                left: 2,
                right: 2,
                bottom: 0,
                child: Tooltip(
                    message: s.transitionStatus,
                    child: Material(
                        color: const Color(0xff343414),
                        child: Text(s.playback.transitionNotice!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9, color: Colors.amber))))),
          if (error != null)
            Positioned(
                left: 2,
                right: 2,
                bottom: 0,
                child: Tooltip(
                    message: error,
                    child: Material(
                        color: const Color(0xff651b19),
                        child: InkWell(
                            onTap: () => _showError(error),
                            child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 3, vertical: 1),
                                child: Text('Error: $error',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 9, color: Colors.white)))))))
        ]);
        return Material(
            color: Colors.black,
            child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.keyO, control: true):
                      () => _command('files'),
                  const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                      () => _command('skin'),
                  const SingleActivator(LogicalKeyboardKey.keyE, control: true):
                      () => _command('equalizer'),
                  const SingleActivator(LogicalKeyboardKey.keyL, control: true):
                      () => _command('playlist'),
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
                            : Center(
                                child: SingleChildScrollView(
                                    child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                    SizedBox(
                                        width: 275,
                                        height: 116,
                                        child: _main()),
                                    TextButton(
                                        onPressed: () => _command('skin'),
                                        child: const Text('Load skin')),
                                    TextButton(
                                        onPressed: () => _command('stream'),
                                        child: const Text(
                                            'Stream hozzáadása / Add stream...')),
                                    if (s.playback.transitionNotice
                                            ?.isNotEmpty ==
                                        true)
                                      Text(s.playback.transitionNotice!),
                                    if (s.flag('eqVisible'))
                                      SizedBox(
                                          width: 275,
                                          height: 116,
                                          child: _equalizer()),
                                    if (s.flag('playlistVisible'))
                                      SizedBox(
                                          width: 275,
                                          height: 232,
                                          child: _playlist()),
                                    if (error != null) Text(error),
                                  ])))))));
      });
  Future<void> _showError(String error) async {
    await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
                insetPadding: const EdgeInsets.all(4),
                contentPadding: const EdgeInsets.all(6),
                content: SingleChildScrollView(
                    child: Text(error, style: const TextStyle(fontSize: 11))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('OK'))
                ]));
    if (mounted) {
      s.skinError = null;
      await _command('dismiss');
      setState(() {});
    }
  }
}

class SourceAddModeDialog extends StatelessWidget {
  const SourceAddModeDialog({super.key});

  @override
  Widget build(BuildContext context) => Dialog(
      insetPadding: const EdgeInsets.all(4),
      child: SizedBox(
          width: 267,
          child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Hozzáadás módja',
                    style: TextStyle(fontSize: 11, height: 1.1)),
                for (final mode in SourceAddMode.values)
                  SizedBox(
                      height: 22,
                      width: double.infinity,
                      child: TextButton(
                          style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(fontSize: 11)),
                          onPressed: () => Navigator.pop(context, mode),
                          child: Text(mode.label, maxLines: 1))),
                SizedBox(
                    height: 22,
                    child: Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                            style: TextButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                textStyle: const TextStyle(fontSize: 11)),
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Mégse')))),
              ]))));
}

class AddStreamDialog extends StatefulWidget {
  const AddStreamDialog({super.key});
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
  Widget build(BuildContext context) => Dialog(
      insetPadding: const EdgeInsets.all(4),
      child: SizedBox(
          width: 267,
          child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Stream hozzáadása / Add stream...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, height: 1.1)),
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
                            child: Text(_error ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 9,
                                    height: 1.1,
                                    color: Colors.red)))),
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
                                onPressed: (index) => setState(() => _kind =
                                    index == 0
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
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      textStyle: const TextStyle(fontSize: 11)),
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Cancel')),
                              TextButton(
                                  style: TextButton.styleFrom(
                                      minimumSize: const Size(0, 24),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      textStyle: const TextStyle(fontSize: 11)),
                                  onPressed: _submit,
                                  child: const Text('Add stream')),
                            ])),
                  ]))));
}
