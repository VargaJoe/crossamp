// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/player_session.dart';
import '../../services/karaoke/lyric_draft.dart';
import '../../services/karaoke/lyrics.dart';
import '../feature_chrome.dart';
import 'karaoke_content.dart';
import 'karaoke_presentation_controller.dart';
import 'lrclib_search_dialog.dart';
import 'lyric_editor_dialog.dart';

/// Android keeps the shared owner; Windows stages are independent display engines.
class KaraokePage extends StatefulWidget {
  const KaraokePage({
    super.key,
    required this.session,
    this.stageOnly = false,
    this.playerBuilder,
    this.initialFullscreen = false,
    this.presentationController,
    this.onRequestMobileFullscreen,
    this.manageMobileFullscreenPolicy = true,
  });
  final PlayerSession session;
  final bool stageOnly;

  /// The existing compact player, attached to the same session and audio owner.
  final WidgetBuilder? playerBuilder;
  final bool initialFullscreen;
  final KaraokePresentationController? presentationController;
  final Future<void> Function()? onRequestMobileFullscreen;
  final bool manageMobileFullscreenPolicy;
  @override
  State<KaraokePage> createState() => _KaraokePageState();
}

class _KaraokePageState extends State<KaraokePage> with WidgetsBindingObserver {
  // Reparent the presentation when fullscreen removes the window frame so its
  // lyric clock, hysteresis and the user's font size survive the transition.
  final _contentKey = GlobalKey();
  final _operatorKey = GlobalKey();
  final _mobilePresentation = KaraokePresentationController();
  bool _fullscreen = false, _changing = false;
  bool _searchOpen = false;
  List<Map<String, dynamic>> _displays = [];
  String? _displayError;
  PlayerSession get session => widget.session;

  Future<void> _editLyrics() async {
    final snapshot = session.karaokeSnapshot;
    final track = snapshot['track'] as Map?;
    final id = track?['id'] as String?;
    if (id == null || snapshot['busy'] == true) return;
    final song = snapshot['song'] as Map?;
    final sheet = song?['sheet'] as Map?;
    final draft = LyricDraft(sheet == null
        ? null
        : LyricSheet.fromJson(Map<String, dynamic>.from(sheet)));
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LyricEditorDialog(
        trackTitle: track?['title'] as String? ?? '',
        draft: draft,
        onPlayPause: () =>
            session.karaokeAction('editorPlayPause', {'trackId': id}),
        onStamp: () => session.lyricStamp(id),
        onSave: (text) => session.saveLyricDraft(id, text,
            recordingId: song?['recordingId'] as String?,
            assetId: song?['assetId'] as String?),
        onExport: exportNewLrc,
      ),
    );
  }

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
    _fullscreen = !session.desktop && widget.initialFullscreen;
    if (_fullscreen && widget.manageMobileFullscreenPolicy) {
      unawaited(_setMobileFullscreenPolicy(true));
    }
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
    if (session.desktop &&
        !widget.stageOnly &&
        session.karaokeSnapshot['stageDetached'] == true) {
      // The detached window owns the sole audience surface. F11 from settings
      // raises that window instead of creating a second local presentation.
      await session.karaokeAction('stage', const {});
      return;
    }
    if (!session.desktop && widget.initialFullscreen) {
      Navigator.of(context).pop();
      return;
    }
    if (!session.desktop &&
        !_fullscreen &&
        widget.onRequestMobileFullscreen != null) {
      await widget.onRequestMobileFullscreen!();
      return;
    }
    _changing = true;
    final next = !_fullscreen;
    try {
      if (session.desktop) {
        await session.setKaraokeFullscreen(next);
      } else {
        await _setMobileFullscreenPolicy(next);
      }
      if (mounted) setState(() => _fullscreen = next);
    } finally {
      _changing = false;
    }
  }

  Future<void> _setMobileFullscreenPolicy(bool value) async {
    await SystemChrome.setPreferredOrientations(value
        ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
        : []);
    await SystemChrome.setEnabledSystemUIMode(
        value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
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
    _mobilePresentation.dispose();
    if (session.onKaraokeTestFullscreen == _toggleFullscreen) {
      session.onKaraokeTestFullscreen = null;
    }
    if (!session.desktop && widget.manageMobileFullscreenPolicy) {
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
        builder: (context, child) {
          final vocal = session.karaokeSnapshot['vocal'];
          final content = _composedContent();
          if (widget.stageOnly || vocal is! Map) return content;
          final label = vocal['recording'] == true
              ? (vocal['paused'] == true ? 'Recording paused' : 'Recording')
              : (vocal['muted'] == true ? 'Mic muted' : 'Mic on');
          return Column(children: [
            if (vocal['active'] == true)
              Material(
                  color: const Color(0xff511e2c),
                  child: Row(children: [
                    const SizedBox(width: 10),
                    const Icon(Icons.mic, color: Colors.white, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text(label,
                            style: const TextStyle(color: Colors.white),
                            maxLines: 1)),
                    TextButton(
                        onPressed: () =>
                            session.karaokeAction('vocal', {'op': 'disable'}),
                        child: const Text('Turn mic off',
                            style: TextStyle(color: Colors.white))),
                  ])),
            Expanded(child: content)
          ]);
        },
      ),
    );
    return PopScope(
        canPop: !_fullscreen || (!session.desktop && widget.initialFullscreen),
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

  Widget _composedContent() {
    final stage = KaraokeContent(
        key: _contentKey,
        snapshot: session.karaokeStageSnapshot,
        onCommand: session.karaokeAction,
        onTransportCommand: session.command,
        stageOnly: true,
        compactStage: !_fullscreen && !widget.stageOnly,
        fullscreen: _fullscreen,
        useMainPlayerTransport: true,
        onFullscreen: _toggleFullscreen,
        presentationController:
            widget.presentationController ?? _mobilePresentation,
        onPresentation: const bool.fromEnvironment('CROSSAMP_TEST')
            ? (value) => unawaited(session.recordKaraokePresentation(value))
            : null);
    if (widget.stageOnly) return stage;
    final settings = KeyedSubtree(
      key: _operatorKey,
      child: KaraokeContent(
          key: const ValueKey('karaoke-operator-content'),
          snapshot: session.karaokeSnapshot,
          settingsOnly: true,
          useMainPlayerTransport: true,
          stageDetachable: session.desktop,
          onSearchLyrics: () => unawaited(_searchLyrics()),
          onEditLyrics: () => unawaited(_editLyrics()),
          onReadPosition: session.lyricStamp,
          onCommand: session.karaokeAction),
    );
    // The operator owns unsaved package edits. Reparent it on resize or
    // detach, and keep it mounted while the presentation covers the controls.
    if (session.controlling || _fullscreen) {
      return Stack(fit: StackFit.expand, children: [
        Offstage(child: ExcludeFocus(child: settings)),
        if (session.controlling)
          const Center(
              child: Text('Return to the local player to use karaoke.',
                  textAlign: TextAlign.center))
        else
          stage,
      ]);
    }
    if (session.desktop && session.karaokeSnapshot['stageDetached'] == true) {
      return settings;
    }
    final preview = DecoratedBox(
        key: const ValueKey('karaoke-stage-preview'),
        decoration: BoxDecoration(
            color: Colors.black,
            border: Border.all(
                color: CrossAmpFeatureScope.of(context).palette.line)),
        child: KeyedSubtree(
            key: ValueKey(session.desktop
                ? 'desktop-karaoke-stage-content'
                : 'mobile-karaoke-stage-content'),
            child: stage));
    return LayoutBuilder(builder: (context, constraints) {
      if (session.desktop && constraints.maxWidth >= 700) {
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 320, child: settings),
          Expanded(child: preview),
        ]);
      }
      return Column(children: [
        Expanded(flex: 4, child: settings),
        const Divider(height: 1),
        Expanded(flex: 7, child: preview),
      ]);
    });
  }
}
