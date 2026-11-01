import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/player_session.dart';
import '../feature_chrome.dart';
import 'karaoke_content.dart';
import 'lrclib_search_dialog.dart';

/// Android keeps the shared owner; Windows stages are independent display engines.
class KaraokePage extends StatefulWidget {
  const KaraokePage({
    super.key,
    required this.session,
    this.stageOnly = false,
    this.playerBuilder,
  });
  final PlayerSession session;
  final bool stageOnly;

  /// The existing compact player, attached to the same session and audio owner.
  final WidgetBuilder? playerBuilder;
  @override
  State<KaraokePage> createState() => _KaraokePageState();
}

class _KaraokePageState extends State<KaraokePage> with WidgetsBindingObserver {
  // Reparent the presentation when fullscreen removes the window frame so its
  // lyric clock, hysteresis and the user's font size survive the transition.
  final _contentKey = GlobalKey();
  bool _fullscreen = false, _changing = false;
  bool _mobilePlayer = false;
  bool _searchOpen = false;
  List<Map<String, dynamic>> _displays = [];
  String? _displayError;
  PlayerSession get session => widget.session;

  Future<void> _searchLyrics() async {
    if (_searchOpen) return;
    final snapshot = session.karaokeSnapshot;
    final track = Map<String, dynamic>.from(snapshot['track'] as Map? ?? {});
    final id = track['id'] as String?;
    if (id == null) return;
    _searchOpen = true;
    try {
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => LrclibSearchDialog(
          trackTitle: track['title'] as String? ?? '',
          initialQuery: [
            track['artist'] as String? ?? '',
            track['searchTitle'] as String? ?? track['title'] as String? ?? ''
          ].where((value) => value.trim().isNotEmpty).join(' '),
          trackDurationMs: (track['durationMs'] as num?)?.toInt() ?? 0,
          existingLyrics: snapshot['song'] != null,
          onSearch: (query) => session.searchKaraokeLyrics(id, query),
          onPreview: (resultId) => session.previewKaraokeLyrics(id, resultId),
          onSave: (resultId, ticket, plain) =>
              session.saveKaraokeLyrics(id, resultId, ticket, plain: plain),
          onCancel: () => session.cancelKaraokeLyricsSearch(id),
        ),
      );
    } finally {
      _searchOpen = false;
      try {
        await session.cancelKaraokeLyricsSearch(id);
      } catch (_) {
        // The owning native window can already be closed during route disposal.
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (const bool.fromEnvironment('CROSSAMP_TEST')) {
      session.onKaraokeTestFullscreen = _toggleFullscreen;
    }
    if (session.desktop && widget.stageOnly) unawaited(_loadDisplays());
  }

  Future<void> _loadDisplays() async {
    try {
      final values = await session.karaokeDisplays();
      if (mounted) {
        setState(() => _displays = [
              for (final value in values) Map<String, dynamic>.from(value)
            ]);
      }
    } catch (error) {
      if (mounted) setState(() => _displayError = '$error');
    }
  }

  Future<void> _moveToDisplay(String id) async {
    try {
      if (_fullscreen) await _toggleFullscreen();
      await session.moveKaraokeStage(id);
      if (mounted) setState(() => _displayError = null);
    } catch (error) {
      if (mounted) setState(() => _displayError = '$error');
    }
    await _loadDisplays();
  }

  Future<void> _toggleFullscreen() async {
    if (_changing) return;
    _changing = true;
    final next = !_fullscreen;
    try {
      if (session.desktop) {
        await session.setKaraokeFullscreen(next);
      } else {
        await SystemChrome.setPreferredOrientations(next
            ? [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight
              ]
            : []);
        await SystemChrome.setEnabledSystemUIMode(
            next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
      }
      if (mounted) setState(() => _fullscreen = next);
    } finally {
      _changing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (session.isMain && !session.desktop) {
      session.owner?.setKaraokeForeground(state == AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed && _fullscreen && !session.desktop) {
      unawaited(
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (session.onKaraokeTestFullscreen == _toggleFullscreen) {
      session.onKaraokeTestFullscreen = null;
    }
    if (!session.desktop) {
      unawaited(SystemChrome.setPreferredOrientations([]));
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = SafeArea(
      child: AnimatedBuilder(
        animation: session,
        builder: (context, child) => KaraokeContent(
          key: _contentKey,
          snapshot: session.karaokeSnapshot,
          onSearchLyrics: () => unawaited(_searchLyrics()),
          onCommand: (op, args) => op == 'stage' && !session.desktop
              ? _toggleFullscreen()
              : session.karaokeAction(op, args),
          stageOnly: widget.stageOnly || _fullscreen,
          fullscreen: _fullscreen,
          onFullscreen: _toggleFullscreen,
          onPresentation: (widget.stageOnly || _fullscreen) &&
                  const bool.fromEnvironment('CROSSAMP_TEST')
              ? (value) => unawaited(session.recordKaraokePresentation(value))
              : null,
          stageDetachable: session.desktop,
          settingsAndStage: !session.desktop,
          playerBuilder:
              !session.desktop && _mobilePlayer ? widget.playerBuilder : null,
          playerLogicalSize: Size(275, session.shaded ? 14 : 116),
        ),
      ),
    );
    return PopScope(
        canPop: !_fullscreen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _fullscreen) unawaited(_toggleFullscreen());
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_fullscreen) unawaited(_toggleFullscreen());
            },
            const SingleActivator(LogicalKeyboardKey.f11): () =>
                unawaited(_toggleFullscreen()),
          },
          child: Focus(
              autofocus: true,
              child: _fullscreen
                  ? Scaffold(backgroundColor: Colors.black, body: content)
                  : CrossAmpPage(
                      title: widget.stageOnly ? 'Karaoke stage' : 'Karaoke',
                      automaticallyImplyLeading: !session.desktop,
                      onClose: session.desktop ? () => session.close() : null,
                      onResizeStart: session.desktop
                          ? (position) => session.beginAuxiliaryResize(position)
                          : null,
                      onResizeUpdate: session.desktop
                          ? (position) =>
                              session.updateAuxiliaryResize(position)
                          : null,
                      onResizeEnd: session.desktop
                          ? () => session.endAuxiliaryResize()
                          : null,
                      actions: [
                        if (!session.desktop && !widget.stageOnly)
                          PopupMenuButton<String>(
                            key: const ValueKey('karaoke-view-menu'),
                            tooltip: 'Karaoke view',
                            constraints: const BoxConstraints(
                                minWidth: 200, maxWidth: 300),
                            icon: const Icon(Icons.view_agenda_outlined),
                            onSelected: (view) {
                              if (view == 'fullscreen') {
                                unawaited(_toggleFullscreen());
                              } else {
                                setState(
                                    () => _mobilePlayer = view == 'player');
                              }
                            },
                            itemBuilder: (_) => [
                              if (widget.playerBuilder != null)
                                CheckedPopupMenuItem(
                                    value: 'player',
                                    checked: _mobilePlayer,
                                    child: const Text('Player and stage')),
                              CheckedPopupMenuItem(
                                  value: 'settings',
                                  checked: !_mobilePlayer,
                                  child: const Text('Settings and stage')),
                              const PopupMenuItem(
                                  value: 'fullscreen',
                                  child: Text('Fullscreen stage')),
                            ],
                          ),
                        if (session.desktop && widget.stageOnly)
                          PopupMenuButton<String>(
                            tooltip: _displayError ?? 'Choose stage display',
                            icon: const Icon(Icons.monitor),
                            onOpened: () => unawaited(_loadDisplays()),
                            onSelected: (id) => unawaited(_moveToDisplay(id)),
                            itemBuilder: (_) => [
                              for (var i = 0; i < _displays.length; i++)
                                PopupMenuItem(
                                    value: _displays[i]['id'] as String,
                                    child: Text(
                                        'Display ${i + 1}${_displays[i]['primary'] == true ? ' · primary' : ''}')),
                            ],
                          ),
                      ],
                      body: content,
                    )),
        ));
  }
}
