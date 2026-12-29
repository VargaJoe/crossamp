// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../services/karaoke/lyrics.dart';
import '../crossamp_theme.dart';
import '../feature_chrome.dart';
import 'karaoke_presentation_controller.dart';
import 'practice_controls.dart';
import 'vocal_controls.dart';
import 'package_controls.dart';

/// A presentation-only karaoke surface. The session remains the audio owner.
///
/// Timeline positions are source milliseconds at receipt, never wall-clock
/// epochs. Each new sequence reanchors the local frame clock; an advancing
/// anchor expires after 250 ms rather than allowing lyrics to drift forever.
class KaraokeContent extends StatefulWidget {
  const KaraokeContent({
    super.key,
    required this.snapshot,
    required this.onCommand,
    this.stageOnly = false,
    this.onFullscreen,
    this.fullscreen = false,
    this.onPresentation,
    this.onSearchLyrics,
    this.onEditLyrics,
    this.onReadPosition,
    this.settingsAndStage = false,
    this.playerBuilder,
    this.playerLogicalSize = const Size(275, 116),
    this.stageDetachable = false,
    this.presentationController,
    this.settingsOnly = false,
    this.compactStage = false,
    this.useMainPlayerTransport = false,
    this.onTransportCommand,
  });

  final Map<String, dynamic> snapshot;
  final Future<void> Function(String, Map<String, dynamic>) onCommand;
  final bool stageOnly;
  final Future<void> Function()? onFullscreen;
  final bool fullscreen;
  final VoidCallback? onSearchLyrics;
  final VoidCallback? onEditLyrics;
  final Future<int> Function(String trackId)? onReadPosition;
  final bool settingsAndStage, stageDetachable;
  final WidgetBuilder? playerBuilder;
  final Size playerLogicalSize;
  final KaraokePresentationController? presentationController;
  final bool settingsOnly, compactStage, useMainPlayerTransport;
  final Future<void> Function(String, Map<String, dynamic>)? onTransportCommand;

  /// Optional test instrumentation after Flutter paints a new timed group.
  /// This observes frame submission, not raster completion, physical display
  /// latency, speaker output, or synchronization between those devices.
  final ValueChanged<Map<String, dynamic>>? onPresentation;

  @override
  State<KaraokeContent> createState() => _KaraokeContentState();
}

class _KaraokeContentState extends State<KaraokeContent>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _frameWatch = Stopwatch()..start();
  Duration _frameTime = Duration.zero;
  Duration _anchorFrameTime = Duration.zero;
  num? _sequence;
  num? _generation;
  String? _anchorTrack;
  String? _anchorAsset;
  bool _anchorActive = false;
  bool _valid = false;
  bool _advancing = false;
  bool _stale = false;
  double _anchorPosition = 0;
  double _frameIntervalMs = 17;
  late KaraokePresentationController _presentation;
  double get _fontSize => _presentation.fontSize;
  double? _delayDrag;
  bool _commandPending = false;
  bool _transportPending = false;
  String? _commandError;
  bool _cueClockInvalid = false;
  List<_LyricGroup> _lyricGroups = const [];
  List<double> _cueTimes = const [];
  String? _parsedAssetId;
  Object? _parsedSheet;
  String? _lastPresentation;
  String? _pendingPresentation;
  String? _builtPresentationIdentity;
  int _presentationTicket = 0;
  Object? _shortCueLayout;
  bool _shortShowNext = false, _shortShowPrevious = false;
  double _shortFontSize = 44;
  final Map<Object, double> _lyricMeasurements = {};

  Map<String, dynamic> get _track => _map(widget.snapshot['track']);
  CrossAmpPalette get _palette => CrossAmpFeatureScope.of(context).palette;
  bool get _mobile => CrossAmpFeatureScope.of(context).mobile;
  bool get _active => widget.snapshot['active'] == true;
  bool get _busy => widget.snapshot['busy'] == true || _commandPending;
  bool get _stageDetached =>
      widget.stageDetachable && widget.snapshot['stageDetached'] == true;

  Map<String, dynamic> get _song {
    final song = _map(widget.snapshot['song']);
    final trackId = _track['id'];
    final selectedId = widget.snapshot['selectedId'];
    // Queue occurrences and recording IDs are different identities. The owner
    // may explicitly include trackId after resolving the recording association.
    if ((selectedId != null && selectedId != trackId) ||
        (song['trackId'] != null && song['trackId'] != trackId)) {
      return const {};
    }
    return song;
  }

  double get _delay => _number(_song['delayMs']).clamp(-10000, 10000);
  double get _displayDelay =>
      _number(widget.snapshot['displayDelayMs']).clamp(-10000, 10000);

  @override
  void initState() {
    super.initState();
    _presentation =
        widget.presentationController ?? KaraokePresentationController();
    _presentation.addListener(_presentationChanged);
    _ticker = createTicker(_tick);
    _receiveSnapshot(force: true);
  }

  @override
  void didUpdateWidget(covariant KaraokeContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presentationController != widget.presentationController) {
      _presentation.removeListener(_presentationChanged);
      if (oldWidget.presentationController == null) _presentation.dispose();
      _presentation =
          widget.presentationController ?? KaraokePresentationController();
      _presentation.addListener(_presentationChanged);
    }
    _receiveSnapshot();
  }

  void _presentationChanged() {
    if (mounted) setState(() {});
  }

  void _receiveSnapshot({bool force = false}) {
    final song = _song;
    final assetId = song['assetId']?.toString();
    final sheet = song['sheet'];
    // Imported asset IDs identify immutable lyric content. Timeline-only
    // snapshots must not sort a 10,000-cue sheet again on every update.
    if (force ||
        assetId != _parsedAssetId ||
        (assetId == null && !identical(sheet, _parsedSheet))) {
      _lyricGroups = _groups(_map(sheet));
      _cueTimes = _lyricGroups.map((group) => group.timeMs).toList();
      _parsedAssetId = assetId;
      _parsedSheet = sheet;
    }
    final timeline = _map(widget.snapshot['timeline']);
    final sequence = timeline['sequence'] as num?;
    final generation = timeline['generation'] as num?;
    final trackId = _track['id']?.toString();
    if (!force &&
        _sequence == sequence &&
        _generation == generation &&
        _anchorTrack == trackId &&
        _anchorAsset == assetId &&
        _anchorActive == _active) {
      return;
    }
    _sequence = sequence;
    _generation = generation;
    _anchorTrack = trackId;
    _anchorAsset = assetId;
    _anchorActive = _active;
    _anchorPosition = math.max(0, _number(timeline['positionMs']));
    _rate = (timeline['rate'] as num?)?.toDouble() ?? 1;
    _loopEndMs = _number(timeline['loopEndMs']);
    _valid = timeline['valid'] == true;
    _advancing = timeline['advancing'] == true;
    _stale = false;
    _anchorFrameTime = _frameTime;
    if (_active && _valid && _advancing) {
      if (!_ticker.isActive) {
        _frameTime = Duration.zero;
        _anchorFrameTime = Duration.zero;
        _ticker.start();
      }
    } else {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    _frameWatch.reset();
    final age = elapsed - _anchorFrameTime;
    final frameInterval = (elapsed - _frameTime).inMicroseconds / 1000;
    if (frameInterval > 0) _frameIntervalMs = frameInterval;
    setState(() {
      _frameTime = elapsed;
      _stale = age >= const Duration(milliseconds: 250);
    });
    if (_stale) _ticker.stop();
  }

  double _rate = 1, _loopEndMs = 0;
  double get _position {
    final elapsed = _active && _valid && _advancing
        ? ((_frameTime - _anchorFrameTime).inMicroseconds / 1000)
            .clamp(0, 250)
            .toDouble()
        : 0.0;
    final position = math.max(0.0, _anchorPosition + elapsed * _rate);
    return _loopEndMs > 0 ? math.min(position, _loopEndMs - .001) : position;
  }

  bool get _waiting => _active && (!_valid || _stale || _cueClockInvalid);

  Future<void> _command(String command,
      [Map<String, dynamic> payload = const {}, bool transport = false]) async {
    if (transport ? _transportPending : _busy) return;
    setState(() {
      if (transport) {
        _transportPending = true;
      } else {
        _commandPending = true;
      }
      _commandError = null;
    });
    try {
      await (transport && widget.onTransportCommand != null
          ? widget.onTransportCommand!(
              command, {...payload, '_karaokeTransport': true})
          : widget.onCommand(command, payload));
    } catch (error) {
      if (mounted) setState(() => _commandError = '$error');
    } finally {
      if (mounted) {
        setState(() {
          if (transport) {
            _transportPending = false;
          } else {
            _commandPending = false;
          }
        });
      }
    }
  }

  Future<void> _fullscreen() async {
    try {
      await widget.onFullscreen?.call();
    } catch (error) {
      if (mounted) setState(() => _commandError = '$error');
    }
  }

  void _adjustDelay(int delta, {bool display = false}) {
    if (!display && _song.isEmpty) return;
    final value = ((display ? _displayDelay : _delay) + delta)
        .clamp(-10000, 10000)
        .round();
    _command(display ? 'displayDelay' : 'delay', {'value': value});
  }

  @override
  void dispose() {
    _ticker.dispose();
    _presentation.removeListener(_presentationChanged);
    if (widget.presentationController == null) _presentation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
            _adjustDelay(-50),
        const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
            _adjustDelay(50),
        if (widget.onFullscreen != null)
          const SingleActivator(LogicalKeyboardKey.keyF): _fullscreen,
        if (widget.fullscreen && widget.onFullscreen != null)
          const SingleActivator(LogicalKeyboardKey.escape): _fullscreen,
      },
      child: Focus(
        autofocus: true,
        child: ColoredBox(
          color: widget.stageOnly ? Colors.black : _palette.background,
          child: DefaultTextStyle(
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                color: widget.stageOnly ? CrossAmpTheme.text : _palette.text,
                fontSize: widget.stageOnly ? 15 : (_mobile ? 14 : 12)),
            child: SafeArea(
              child: widget.settingsOnly
                  ? _operatorPage(preview: false)
                  : widget.stageOnly
                      ? _stagePage(compact: widget.compactStage)
                      : widget.playerBuilder != null
                          ? _playerAndStage()
                          : widget.settingsAndStage
                              ? _settingsAndStage()
                              : _operatorPage(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _operatorPage({bool preview = true}) {
    final tracks = (widget.snapshot['tracks'] as List? ?? const [])
        .map(_map)
        .where((track) => track['id'] != null)
        .toList();
    final uniqueTracks = <String, Map<String, dynamic>>{
      for (final track in tracks) track['id'].toString(): track,
    };
    final selected = widget.snapshot['selectedId']?.toString();
    final selectedValue = uniqueTracks.containsKey(selected) ? selected : null;
    final song = _song;
    final sheet = _map(song['sheet']);
    final warnings = sheet['warnings'] as List? ?? const [];
    final groups = _lyricGroups;
    final error = widget.snapshot['error']?.toString() ?? _commandError;
    return ListView(
      key: const ValueKey('karaoke-settings-scroll'),
      padding: EdgeInsets.all(_mobile ? 8 : 6),
      children: [
        _operatorSection(
            'PREPARE A SONG',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (uniqueTracks.isNotEmpty)
                DropdownButtonFormField<String>(
                  key: ValueKey('karaoke-track-$selectedValue'),
                  value: selectedValue,
                  isExpanded: true,
                  isDense: true,
                  iconSize: 18,
                  dropdownColor: _palette.surface,
                  style: DefaultTextStyle.of(context).style,
                  decoration: InputDecoration(
                      semanticCounterText: 'Selected local track',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 8, vertical: _mobile ? 14 : 8),
                      border: const OutlineInputBorder(
                          borderRadius: BorderRadius.zero)),
                  items: uniqueTracks.entries
                      .map((entry) => DropdownMenuItem(
                            value: entry.key,
                            child: Text(_title(entry.value),
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: _busy
                      ? null
                      : (id) {
                          if (id != null) _command('chooseTrack', {'id': id});
                        },
                )
              else
                const Text(
                    'Add a local track to the playlist to prepare karaoke.'),
              const SizedBox(height: 6),
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  if (widget.onSearchLyrics != null)
                    _button('Search LRCLIB…', Icons.search,
                        _track.isEmpty ? null : widget.onSearchLyrics),
                  _button('Import lyrics…', Icons.lyrics_outlined,
                      _track.isEmpty ? null : () => _command('import')),
                  if (widget.onEditLyrics != null)
                    _button('Edit lyrics…', Icons.edit_outlined,
                        selectedValue == null ? null : widget.onEditLyrics),
                  _button('Play selected', Icons.play_arrow,
                      _track.isEmpty ? null : () => _command('start'),
                      primary: true),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                  'Prepare this selection while the stage follows the main player.',
                  style: TextStyle(color: _palette.muted)),
            ])),
        _operatorSection(
            'LYRICS & TIMING',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (song.isNotEmpty) ...[
                Text('Lyrics: ${song['lyricName'] ?? 'Imported lyrics'}'),
                Text(_lyricGroups.isEmpty
                    ? (sheet['originalText']?.toString().trim().isNotEmpty ==
                            true
                        ? 'Untimed lyric sheet'
                        : 'Empty lyric sheet')
                    : '${_lyricGroups.length} timed lyric groups'),
              ] else
                Text('No lyrics saved for this selection.',
                    style: TextStyle(color: _palette.muted)),
              for (final warning in warnings)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Lyrics warning: $warning',
                      style: TextStyle(color: _palette.accent)),
                ),
              if (error != null && error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(error, style: TextStyle(color: _palette.text)),
                  ),
                ),
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 6),
              if (song.isNotEmpty) _delayControls(),
            ])),
        if (widget.snapshot['packages'] is Map)
          _operatorSection(
              'KARAOKE PACKAGES',
              PackageControls(
                  state: _map(widget.snapshot['packages']),
                  selected: selectedValue,
                  busy: _busy,
                  position: _map(widget.snapshot['practice'])['available'] ==
                          true
                      ? _map(widget.snapshot['practice'])['positionMs'] as int?
                      : null,
                  play: () => _command('start'),
                  send: (op, values) => widget
                      .onCommand('package', {'op': op, 'values': values}))),
        if (widget.snapshot['practice'] is Map &&
            selected != null &&
            widget.onReadPosition != null)
          _operatorSection(
              'PRACTICE',
              PracticeControls(
                  key: ValueKey('practice-$selected-$_parsedAssetId'),
                  state: _map(widget.snapshot['practice']),
                  busy: _busy,
                  times: _cueTimes,
                  line: (i) => groups[i].text,
                  delayMs: _delay.round(),
                  position: () => widget.onReadPosition!(selected),
                  apply: (settings) => _command(
                      'practice', {'id': selected, ...settings.toJson()}))),
        if (widget.snapshot['vocal'] is Map)
          _operatorSection(
              'MICROPHONE & RECORDING',
              VocalControls(
                  state: _map(widget.snapshot['vocal']),
                  send: (op, values) =>
                      widget.onCommand('vocal', {'op': op, 'values': values}))),
        _operatorSection(
            'STAGE',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  _stageDetached
                      ? 'Stage is in its own window.'
                      : 'Live preview follows the current music automatically.',
                  style: TextStyle(color: _palette.muted)),
              if (widget.stageDetachable || !widget.useMainPlayerTransport) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 5, runSpacing: 5, children: [
                  _button(
                      widget.stageDetachable
                          ? (_stageDetached ? 'Reattach stage' : 'Detach stage')
                          : 'Open stage',
                      Icons.desktop_windows,
                      () => _command(_stageDetached ? 'attachStage' : 'stage')),
                  if (_stageDetached)
                    _button('Show stage', Icons.open_in_new,
                        () => _command('stage')),
                ]),
              ],
              if (widget.snapshot.containsKey('displayDelayMs')) ...[
                const SizedBox(height: 8),
                _displayDelayControls(),
              ],
              if (_stageDetached) ...[
                const SizedBox(height: 6),
                const Text(
                    'Close its window or reattach it here to restore the preview.'),
              ],
            ])),
        if (preview && !_stageDetached) ...[
          const SizedBox(height: 6),
          DecoratedBox(
            key: const ValueKey('karaoke-stage-preview'),
            decoration: BoxDecoration(
              color: Colors.black,
              border: Border.all(color: _palette.line),
            ),
            child: DefaultTextStyle(
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium!
                  .copyWith(color: CrossAmpTheme.text, fontSize: 15),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _stageBody(),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _operatorSection(String title, Widget child) => Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
          color: _palette.surfaceSoft,
          border: Border.all(color: _palette.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
                color: _palette.surface,
                border: Border(bottom: BorderSide(color: _palette.line))),
            child: Text(title,
                style: TextStyle(
                    color: _palette.accent,
                    fontSize: _mobile ? 12 : 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .8))),
        Padding(padding: const EdgeInsets.all(8), child: child),
      ]));

  double _lyricHeight(String text, double width, double size,
      {bool bold = false}) {
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
        fontSize: size,
        height: 1.3,
        fontWeight: bold ? FontWeight.bold : FontWeight.normal);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final key = (text, width, style, scaler, direction);
    final cached = _lyricMeasurements[key];
    if (cached != null) return cached;
    final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: scaler,
        textDirection: direction)
      ..layout(maxWidth: width);
    final height = painter.height;
    painter.dispose();
    if (_lyricMeasurements.length >= 16) {
      _lyricMeasurements.remove(_lyricMeasurements.keys.first);
    }
    _lyricMeasurements[key] = height;
    return height;
  }

  Widget _settingsAndStage() => Column(children: [
        Expanded(flex: 4, child: _operatorPage(preview: false)),
        const Divider(height: 1),
        Expanded(flex: 7, child: _embeddedStage()),
      ]);

  Widget _playerAndStage() => LayoutBuilder(builder: (context, constraints) {
        final logical = widget.playerLogicalSize;
        final scale = math.max(
            0.0,
            math.min(constraints.maxWidth / logical.width,
                constraints.maxHeight * .35 / logical.height));
        return Column(children: [
          SizedBox(
              key: const ValueKey('karaoke-main-player'),
              width: logical.width * scale,
              height: logical.height * scale,
              child: FittedBox(
                  child: MediaQuery.withNoTextScaling(
                      child: SizedBox.fromSize(
                          size: logical,
                          child: Builder(builder: widget.playerBuilder!))))),
          Expanded(child: _embeddedStage()),
        ]);
      });

  Widget _embeddedStage() => DecoratedBox(
      key: const ValueKey('karaoke-stage-preview'),
      decoration: BoxDecoration(
          color: Colors.black, border: Border.all(color: _palette.line)),
      child: DefaultTextStyle(
          style: Theme.of(context)
              .textTheme
              .bodyMedium!
              .copyWith(color: CrossAmpTheme.text, fontSize: 15),
          child: _stagePage(compact: true)));

  Widget _stagePage({bool compact = false}) => LayoutBuilder(
        builder: (context, constraints) {
          if (compact || widget.fullscreen) {
            // Every fullscreen aspect ratio owns a bounded canvas. Chrome stays
            // at its edges, independent of the lyric block's intrinsic height.
            final headerHeight = math.max(
                48.0,
                MediaQuery.textScalerOf(context)
                        .scale(widget.fullscreen ? 29 : 15) *
                    1.5);
            final compactPlayback = _presentation.playbackControlsVisible &&
                constraints.maxHeight - 16 < headerHeight + 56 + 48;
            return Padding(
                key: widget.fullscreen
                    ? const ValueKey('karaoke-fullscreen-stage')
                    : null,
                padding: const EdgeInsets.all(8),
                child: _stageBody(
                    finiteStage: true, compactPlaybackChrome: compactPlayback));
          }
          return SingleChildScrollView(
            key: const ValueKey('karaoke-stage-scroll'),
            padding: EdgeInsets.all(compact ? 8 : 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  minHeight:
                      math.max(0, constraints.maxHeight - (compact ? 16 : 40))),
              child: _stageBody(compact: compact),
            ),
          );
        },
      );

  Widget _stageBody(
      {bool compact = false,
      bool finiteStage = false,
      bool compactPlaybackChrome = false}) {
    final sheet = _map(_song['sheet']);
    final groups = _lyricGroups;
    final originalText = sheet['originalText']?.toString().trim() ?? '';
    final nextTitle = widget.snapshot['nextTitle']?.toString().trim() ?? '';
    final lyricPosition = _position - _delay - _displayDelay;
    var lower = 0;
    var upper = groups.length;
    while (lower < upper) {
      final middle = (lower + upper) ~/ 2;
      if (groups[middle].timeMs <= lyricPosition) {
        lower = middle + 1;
      } else {
        upper = middle;
      }
    }
    var currentIndex = lower - 1;
    // Device callbacks advance source frames in blocks. A new anchor may be a
    // few milliseconds behind the previous interpolated frame near a cue edge.
    // Within one unchanged source generation lyrics progress forwards. Keeping
    // the last group avoids A -> B -> A flashes without biasing future source
    // positions or accumulating drift. Seeks and timing edits reset this gate.
    final cueContext =
        '$_generation|$_anchorTrack|$_anchorAsset|$_delay|$_displayDelay|$_active';
    final retained = _presentation.retainCue(cueContext, currentIndex,
        lyricPosition, _cueTimes, _active && _valid && !_stale);
    currentIndex = retained.$1;
    _cueClockInvalid = retained.$2;
    final previous = currentIndex > 0 ? groups[currentIndex - 1].text : '';
    final current = currentIndex >= 0 ? groups[currentIndex].text : '';
    final highlighted = currentIndex >= 0 && _active && !_waiting
        ? groups[currentIndex].highlightAt(lyricPosition)
        : null;
    final nextIndex = currentIndex + 1;
    final next = nextIndex < groups.length ? groups[nextIndex].text : '';
    final timeline = _map(widget.snapshot['timeline']);
    final status = timeline['status']?.toString() ?? 'stopped';
    if (widget.onPresentation != null) {
      if (_active && !_waiting && currentIndex >= 0) {
        _reportPresentation(groups[currentIndex]);
      } else {
        _builtPresentationIdentity = null;
        _pendingPresentation = null;
        _presentationTicket++;
      }
    }
    if (finiteStage) {
      final title = _track.isEmpty ? 'CrossAmp' : _title(_track);
      return Column(children: [
        if (compactPlaybackChrome)
          _stagePlaybackControls(compact: true)
        else
          Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                  if (widget.fullscreen)
                    const Text('CROSSAMP · KARAOKE',
                        key: ValueKey('karaoke-fullscreen-brand'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: CrossAmpTheme.accent,
                            fontSize: 14,
                            letterSpacing: 1.5)),
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: CrossAmpTheme.muted)),
                ])),
            if (status != 'playing')
              ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 100),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(status == 'paused' ? 'Paused' : 'Ready',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: CrossAmpTheme.muted, fontSize: 12)))),
            _stageControls(),
          ]),
        Expanded(child: LayoutBuilder(builder: (context, constraints) {
          final cue = current.isEmpty ? 'Instrumental break' : current;

          final layout = (
            cue,
            widget.fullscreen ? previous : '',
            next,
            _fontSize,
            constraints.biggest,
            MediaQuery.textScalerOf(context),
            DefaultTextStyle.of(context).style,
            Directionality.of(context)
          );
          if (_shortCueLayout != layout) {
            _shortCueLayout = layout;
            _shortFontSize = _fontSize;
            if (_lyricHeight(cue, constraints.maxWidth, _shortFontSize,
                    bold: true) >
                constraints.maxHeight) {
              // The preference survives a small viewport. Only the rendered
              // current cue fits this finite body, then grows back with it.
              var low = .1, high = _fontSize;
              for (var i = 0; i < 12; i++) {
                final middle = (low + high) / 2;
                if (_lyricHeight(cue, constraints.maxWidth, middle,
                        bold: true) <=
                    constraints.maxHeight) {
                  low = middle;
                } else {
                  high = middle;
                }
              }
              _shortFontSize = low;
            }
            _shortShowNext = next.isNotEmpty &&
                _lyricHeight(cue, constraints.maxWidth, _shortFontSize,
                            bold: true) +
                        _lyricHeight(
                            next, constraints.maxWidth, _shortFontSize * .64) +
                        12 <=
                    constraints.maxHeight;
            _shortShowPrevious = widget.fullscreen &&
                previous.isNotEmpty &&
                _lyricHeight(cue, constraints.maxWidth, _shortFontSize,
                            bold: true) +
                        _lyricHeight(previous, constraints.maxWidth,
                            _shortFontSize * .64) +
                        12 +
                        (_shortShowNext
                            ? _lyricHeight(next, constraints.maxWidth,
                                    _shortFontSize * .64) +
                                12
                            : 0) <=
                    constraints.maxHeight;
          }
          return SingleChildScrollView(
              key: ValueKey(widget.fullscreen
                  ? 'karaoke-fullscreen-lyrics-viewport'
                  : 'karaoke-embedded-lyrics-viewport'),
              child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_song.isEmpty)
                          _stageMessage(
                              widget.snapshot['fallback']?.toString() ??
                                  'Enjoy the music')
                        else if (groups.isEmpty) ...[
                          _stageMessage(originalText.isEmpty
                              ? 'Enjoy the music'
                              : 'Lyrics'),
                          if (originalText.isNotEmpty)
                            Text(originalText,
                                key: const ValueKey('karaoke-plain-lyrics'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: _fontSize, height: 1.35)),
                        ] else if (_waiting)
                          _stageMessage('Lyrics will appear with the music')
                        else ...[
                          if (_shortShowPrevious) ...[
                            _lyricLine(previous, 'karaoke-previous',
                                current: false, fontSize: _shortFontSize),
                            const SizedBox(height: 12),
                          ],
                          Semantics(
                              liveRegion: true,
                              child: _lyricLine(cue, 'karaoke-current',
                                  current: true,
                                  highlighted: highlighted,
                                  fontSize: _shortFontSize,
                                  instrumental: current.isEmpty)),
                          if (_shortShowNext) ...[
                            const SizedBox(height: 12),
                            _lyricLine(next, 'karaoke-next',
                                current: false, fontSize: _shortFontSize),
                          ],
                        ],
                      ])));
        })),
        if (_presentation.playbackControlsVisible && !compactPlaybackChrome)
          _stagePlaybackControls(),
      ]);
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (!compact)
              const Text('CROSSAMP · KARAOKE',
                  style: TextStyle(
                      color: CrossAmpTheme.accent, letterSpacing: 1.5)),
            _stageControls(),
          ],
        ),
        if (!compact) ...[
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(_track.isEmpty ? 'CrossAmp' : _title(_track),
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          status == 'playing'
              ? 'Now playing'
              : status == 'paused'
                  ? 'Paused'
                  : 'Ready for the music',
          textAlign: TextAlign.center,
          style: TextStyle(
              color: CrossAmpTheme.muted, fontSize: compact ? 12 : null),
        ),
        SizedBox(height: compact ? 8 : 28),
        if (_song.isEmpty)
          _stageMessage(
              widget.snapshot['fallback']?.toString() ?? 'Enjoy the music')
        else if (groups.isEmpty) ...[
          _stageMessage(originalText.isEmpty ? 'Enjoy the music' : 'Lyrics'),
          if (originalText.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(originalText,
                key: const ValueKey('karaoke-plain-lyrics'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: _fontSize, height: 1.35)),
          ],
        ] else if (_waiting)
          _stageMessage('Lyrics will appear with the music')
        else ...[
          if (!compact && previous.isNotEmpty)
            _lyricLine(previous, 'karaoke-previous', current: false),
          SizedBox(height: compact ? 0 : 16),
          Semantics(
            liveRegion: true,
            child: _lyricLine(current.isEmpty ? 'Instrumental break' : current,
                'karaoke-current',
                current: true,
                highlighted: highlighted,
                instrumental: current.isEmpty),
          ),
          const SizedBox(height: 16),
          if (next.isNotEmpty) _lyricLine(next, 'karaoke-next', current: false),
        ],
        const SizedBox(height: 28),
        if (nextTitle.isNotEmpty)
          Text('Next song: $nextTitle',
              textAlign: TextAlign.center,
              style: const TextStyle(color: CrossAmpTheme.muted, fontSize: 18)),
        if (_presentation.playbackControlsVisible) _stagePlaybackControls(),
      ],
    );
  }

  Widget _stageControls() => Wrap(children: [
        _playbackControlsToggle(),
        IconButton(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            tooltip: 'Smaller lyrics',
            color: CrossAmpTheme.text,
            disabledColor: CrossAmpTheme.muted,
            onPressed:
                _fontSize <= 24 ? null : () => _presentation.adjustFont(-4),
            icon: const Icon(Icons.text_decrease)),
        IconButton(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            tooltip: 'Larger lyrics',
            color: CrossAmpTheme.text,
            disabledColor: CrossAmpTheme.muted,
            onPressed:
                _fontSize >= 96 ? null : () => _presentation.adjustFont(4),
            icon: const Icon(Icons.text_increase)),
        if (widget.onFullscreen != null) _fullscreenControl(),
      ]);

  Widget _playbackControlsToggle() => IconButton(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      tooltip: _presentation.playbackControlsVisible
          ? 'Hide playback controls'
          : 'Show playback controls',
      isSelected: _presentation.playbackControlsVisible,
      color: _presentation.playbackControlsVisible
          ? CrossAmpTheme.accent
          : CrossAmpTheme.text,
      onPressed: _presentation.togglePlaybackControls,
      icon: const Icon(Icons.tune));

  Widget _fullscreenControl() => IconButton(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      color: CrossAmpTheme.text,
      tooltip: widget.fullscreen ? 'Exit fullscreen' : 'Enter fullscreen',
      onPressed: _fullscreen,
      icon: Icon(widget.fullscreen ? Icons.fullscreen_exit : Icons.fullscreen));

  Widget _lyricLine(String text, String key,
      {required bool current,
      TextSpan? highlighted,
      bool instrumental = false,
      double? fontSize}) {
    final style = TextStyle(
      fontSize: (fontSize ?? _fontSize) * (current ? 1 : .64),
      height: 1.3,
      color: current ? CrossAmpTheme.accent : CrossAmpTheme.muted,
      fontWeight: current ? FontWeight.bold : FontWeight.normal,
      fontStyle: instrumental ? FontStyle.italic : FontStyle.normal,
    );
    if (highlighted != null) {
      return Text.rich(highlighted,
          key: ValueKey(key),
          semanticsLabel: text,
          textAlign: TextAlign.center,
          softWrap: true,
          style: style);
    }
    return Text(text,
        key: ValueKey(key),
        textAlign: TextAlign.center,
        softWrap: true,
        style: style);
  }

  void _reportPresentation(_LyricGroup group) {
    final trackId = _track['id']?.toString();
    final assetId = _song['assetId']?.toString();
    final identity =
        '$_generation|$trackId|$assetId|${group.timeMs}|${group.text}';
    _builtPresentationIdentity = identity;
    if (_lastPresentation == identity || _pendingPresentation == identity) {
      return;
    }
    _pendingPresentation = identity;
    final ticket = ++_presentationTicket;
    final generation = _generation;
    final sequence = _sequence;
    final sourcePosition = _position;
    final anchorUncertainty =
        _number(_map(widget.snapshot['timeline'])['uncertaintyMs']);
    final rate = _rate;
    final frameUncertainty = _frameIntervalMs * rate;
    final advancing = _advancing;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ticket != _presentationTicket) return;
      _pendingPresentation = null;
      if (!_active ||
          _waiting ||
          _builtPresentationIdentity != identity ||
          _generation != generation ||
          _track['id']?.toString() != trackId ||
          _song['assetId']?.toString() != assetId) {
        return;
      }
      _lastPresentation = identity;
      final submissionElapsedMs = _frameWatch.elapsedMicroseconds / 1000;
      widget.onPresentation?.call({
        'cueTimeMs': group.timeMs.round(),
        'sourcePositionMs': sourcePosition,
        'submissionSourcePositionMs':
            sourcePosition + (advancing ? submissionElapsedMs * rate : 0),
        'frameSubmissionElapsedMs': submissionElapsedMs,
        'anchorUncertaintyMs': anchorUncertainty,
        'frameClockUncertaintyMs': frameUncertainty,
        'generation': generation,
        'sequence': sequence,
        'waiting': false,
        'trackId': trackId,
        'assetId': assetId,
      });
    });
  }

  Widget _stageMessage(String text) => Text(text,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: _fontSize * .64, color: CrossAmpTheme.muted));

  Widget _delayControls() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Lyrics delay: ${_signed(_delayDrag ?? _delay)} ms'),
          Text('Positive delay shows lyrics later. Range: ±10 seconds.',
              style: TextStyle(color: _palette.muted)),
          _operatorSlider(Slider(
            value: _delayDrag ?? _delay,
            min: -10000,
            max: 10000,
            divisions: 400,
            label: '${_signed(_delayDrag ?? _delay)} ms',
            semanticFormatterCallback: (value) =>
                '${_signed(value)} milliseconds',
            onChanged:
                _busy ? null : (value) => setState(() => _delayDrag = value),
            onChangeEnd: (value) {
              setState(() => _delayDrag = null);
              _command('delay', {'value': (value / 50).round() * 50});
            },
          )),
          Wrap(spacing: 5, runSpacing: 5, children: [
            _button('Lyrics earlier · 50 ms', Icons.keyboard_arrow_left,
                () => _adjustDelay(-50)),
            _button('Lyrics later · 50 ms', Icons.keyboard_arrow_right,
                () => _adjustDelay(50)),
            _button('Reset lyrics delay', Icons.restart_alt,
                () => _command('delay', {'value': 0})),
          ]),
        ],
      );

  Widget _displayDelayControls() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Display calibration: ${_signed(_displayDelay)} ms'),
          Text('This display/session only; separate from the song delay.',
              style: TextStyle(color: _palette.muted)),
          Wrap(spacing: 5, runSpacing: 5, children: [
            _button('Display earlier · 50 ms', Icons.keyboard_arrow_left,
                () => _adjustDelay(-50, display: true)),
            _button('Display later · 50 ms', Icons.keyboard_arrow_right,
                () => _adjustDelay(50, display: true)),
            _button('Reset display calibration', Icons.restart_alt,
                () => _command('displayDelay', {'value': 0})),
          ]),
        ],
      );

  Widget _stagePlaybackControls({bool compact = false}) {
    final playing = _map(widget.snapshot['timeline'])['status'] == 'playing';
    final available = widget.snapshot['canPlay'] as bool? ??
        (_track.isNotEmpty ||
            (widget.snapshot['tracks'] as List? ?? const []).isNotEmpty);
    Widget action(String label, IconData icon, String command) => IconButton(
        tooltip: label,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        color: CrossAmpTheme.text,
        disabledColor: CrossAmpTheme.muted,
        onPressed: available && !_transportPending
            ? () => _command(command, const {}, true)
            : null,
        icon: Icon(icon));
    return Padding(
        key: const ValueKey('karaoke-stage-playback-controls'),
        padding: EdgeInsets.only(top: compact ? 0 : 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          action('Previous track', Icons.skip_previous, 'previous'),
          action(playing ? 'Pause' : 'Play',
              playing ? Icons.pause : Icons.play_arrow, 'playPause'),
          action('Next track', Icons.skip_next, 'next'),
          if (compact) ...[
            _playbackControlsToggle(),
            if (widget.onFullscreen != null) _fullscreenControl(),
          ],
        ]));
  }

  Widget _button(String label, IconData icon, VoidCallback? onPressed,
      {bool primary = false}) {
    return OutlinedButton.icon(
      onPressed: _busy ? null : onPressed,
      style: OutlinedButton.styleFrom(
          minimumSize: Size(_mobile ? 48 : 0, _mobile ? 48 : 28),
          padding: EdgeInsets.symmetric(
              horizontal: _mobile ? 10 : 7, vertical: _mobile ? 8 : 4),
          foregroundColor: primary ? _palette.accent : _palette.text,
          backgroundColor: primary ? _palette.selected : _palette.surface,
          side: BorderSide(color: primary ? _palette.accent : _palette.line),
          shape: const RoundedRectangleBorder(),
          elevation: 0,
          textStyle: DefaultTextStyle.of(context).style),
      icon: Icon(icon, size: _mobile ? 19 : 16),
      label: Text(label),
    );
  }

  Widget _operatorSlider(Slider child) => SizedBox(
      height: _mobile ? 48 : 28,
      child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              activeTrackColor: _palette.accent,
              inactiveTrackColor: _palette.line,
              thumbColor: _palette.text,
              overlayColor: _palette.accent.withValues(alpha: .14),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12)),
          child: child));
}

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

double _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : 0;

String _title(Map<String, dynamic> track) =>
    track['title']?.toString().trim().isNotEmpty == true
        ? track['title'].toString()
        : 'Local track';

String _signed(double value) => '${value >= 0 ? '+' : ''}${value.round()}';

class _LyricGroup {
  _LyricGroup(this.timeMs, this.text, this.timedLines);
  final double timeMs;
  final String text;
  final List<_TimedLine> timedLines;
  TextSpan? _highlighted;

  TextSpan? highlightAt(double position) {
    // Each simultaneous line can have its own active word. Rebuild the
    // colored spans only when an interval changes, including after a seek.
    var changed = false;
    for (final line in timedLines) {
      if (line.update(position)) changed = true;
    }
    if (!changed) return _highlighted;
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final line in timedLines) {
      final word = line.active;
      if (word == null) continue;
      spans.add(TextSpan(text: text.substring(cursor, word.from)));
      spans.add(TextSpan(
          text: text.substring(word.from, word.to),
          style: const TextStyle(
              color: CrossAmpTheme.background,
              backgroundColor: CrossAmpTheme.accent)));
      cursor = word.to;
    }
    if (spans.isEmpty) return _highlighted = null;
    spans.add(TextSpan(text: text.substring(cursor)));
    return _highlighted = TextSpan(children: spans);
  }
}

typedef _WordRange = ({int startMs, int endMs, int from, int to});

class _TimedLine {
  _TimedLine(List<LyricWord> words, int offset) {
    for (final word in words) {
      final end = offset + word.text.length;
      ranges.add((
        startMs: word.startMs,
        endMs: word.endMs,
        from: end - word.text.trimLeft().length,
        to: offset + word.text.trimRight().length,
      ));
      offset = end;
    }
  }

  final ranges = <_WordRange>[];
  _WordRange? active;

  bool update(double position) {
    var lower = 0;
    var upper = ranges.length;
    while (lower < upper) {
      final middle = (lower + upper) ~/ 2;
      if (ranges[middle].endMs <= position) {
        lower = middle + 1;
      } else {
        upper = middle;
      }
    }
    final next = lower < ranges.length && ranges[lower].startMs <= position
        ? ranges[lower]
        : null;
    if (next == active) return false;
    active = next;
    return true;
  }
}

List<_LyricGroup> _groups(Map<String, dynamic> sheet) {
  final cues = (sheet['cues'] as List? ?? const [])
      .map(_map)
      .indexed
      .where((entry) => entry.$2['timeMs'] is num)
      .toList()
    ..sort((a, b) {
      final time = _number(a.$2['timeMs']).compareTo(_number(b.$2['timeMs']));
      return time != 0 ? time : a.$1.compareTo(b.$1);
    });
  final groups = <_LyricGroup>[];
  var start = 0;
  while (start < cues.length) {
    final time = _number(cues[start].$2['timeMs']);
    var end = start + 1;
    while (end < cues.length && _number(cues[end].$2['timeMs']) == time) {
      end++;
    }
    final nextMs = end < cues.length ? _number(cues[end].$2['timeMs']) : null;
    final text = StringBuffer();
    final timed = <_TimedLine>[];
    for (var i = start; i < end; i++) {
      final cue = cues[i].$2;
      final line = cue['text']?.toString().trim() ?? '';
      if (line.isEmpty) continue;
      if (text.isNotEmpty) text.writeln();
      final words = LyricWord.fromSnapshot(cue['words'], line, time, nextMs);
      if (words.isNotEmpty) timed.add(_TimedLine(words, text.length));
      text.write(line);
    }
    groups.add(_LyricGroup(time, text.toString(), timed));
    start = end;
  }
  return groups;
}
