import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/skin_service.dart';
import '../crossamp_theme.dart';
import 'sprite_atlas.dart';

const _silver = CrossAmpTheme.muted;
const _green = CrossAmpTheme.accent;
const _panel = CrossAmpTheme.background;
const _black = CrossAmpTheme.surfaceSoft;
// Keep the existing display overlays when drawing an imported bitmap skin.
const _skinDisplayBackground = Color(0xff080b08);
const _small =
    TextStyle(fontSize: 8, height: 1, fontFamily: 'Segoe UI', color: _silver);
Rect _r(double x, double y, double w, double h) => Rect.fromLTWH(x, y, w, h);
Widget _at(double x, double y, double w, double h, Widget child) =>
    Positioned(left: x, top: y, width: w, height: h, child: child);
String _time(Duration value) {
  final seconds = math.max(0, value.inSeconds);
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Playback and native-window state are owned by the caller.
class ClassicMainPanel extends StatelessWidget {
  const ClassicMainPanel(
      {super.key,
      this.skin,
      this.visualizer,
      this.transitionStatus,
      this.live = false,
      required this.title,
      required this.position,
      required this.duration,
      required this.seekIdentity,
      required this.playback,
      required this.volume,
      required this.eqVisible,
      required this.playlistVisible,
      required this.shaded,
      required this.remaining,
      required this.onPlay,
      required this.onPause,
      required this.onStop,
      required this.onPrevious,
      required this.onNext,
      required this.onOpenSources,
      required this.onToggleEq,
      required this.onTogglePlaylist,
      required this.onOpenMenu,
      required this.onMinimize,
      required this.onClose,
      required this.onToggleShade,
      required this.onToggleTime,
      required this.onDrag,
      required this.onVolumeChanged,
      required this.onSeek,
      this.balance = 0,
      this.onBalanceChanged,
      this.sampleRate,
      this.channels,
      this.bitrateKbps,
      this.shuffle = false,
      this.repeat = false,
      this.onToggleShuffle,
      this.onToggleRepeat});
  final SkinImageCache? skin;
  final Widget? visualizer;
  final String title, playback;
  final String? transitionStatus;
  final bool live;
  final Duration position, duration;
  final String seekIdentity;
  final double volume;
  final double balance;
  final int? sampleRate, channels, bitrateKbps;
  final ValueChanged<double>? onBalanceChanged;
  final bool eqVisible, playlistVisible, shaded, remaining, shuffle, repeat;
  final VoidCallback onPlay,
      onPause,
      onStop,
      onPrevious,
      onNext,
      onOpenSources,
      onToggleEq,
      onTogglePlaylist,
      onOpenMenu,
      onMinimize,
      onClose,
      onToggleShade,
      onToggleTime,
      onDrag;
  final VoidCallback? onToggleShuffle, onToggleRepeat;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<Duration> onSeek;

  Widget _trackTitle(SkinImageCache? skin, String text) {
    final marquee = _Marquee(image: skin?.text, text: text);
    if (transitionStatus == null) return marquee;
    return Tooltip(
        message:
            '$text\n$transitionStatus\nPlayer menu → Transition between tracks',
        child: marquee);
  }

  @override
  Widget build(BuildContext context) {
    final s = skin;
    final time = remaining && duration > Duration.zero && !live
        ? duration - position
        : position;
    final progress = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final transports = [onPrevious, onPlay, onPause, onStop, onNext];
    const labels = ['Previous', 'Play', 'Pause', 'Stop', 'Next'];
    const icons = [
      Icons.skip_previous,
      Icons.play_arrow,
      Icons.pause,
      Icons.stop,
      Icons.skip_next
    ];
    final children = <Widget>[
      Positioned.fill(
          child: CustomPaint(
              painter: _MainPainter(s, shaded, playback, time,
                  remaining && duration > Duration.zero && !live, channels))),
      _at(
          0,
          0,
          275,
          14,
          _DragBar(
              label: 'Move player',
              onDrag: onDrag,
              onDoubleTap: onToggleShade)),
      _at(
          6,
          3,
          9,
          9,
          _SkinButton(
              label: 'Player menu',
              image: s?.titleBar,
              normal: _r(0, 0, 9, 9),
              pressed: _r(0, 9, 9, 9),
              icon: Icons.apps_rounded,
              onPressed: onOpenMenu)),
      _at(
          244,
          3,
          9,
          9,
          _SkinButton(
              label: 'Minimize',
              image: s?.titleBar,
              normal: _r(9, 0, 9, 9),
              pressed: _r(9, 9, 9, 9),
              icon: Icons.minimize,
              onPressed: onMinimize)),
      _at(
          254,
          3,
          9,
          9,
          _SkinButton(
              label: shaded ? 'Expand player' : 'Shade player',
              image: s?.titleBar,
              normal: _r(0, shaded ? 27 : 18, 9, 9),
              pressed: _r(9, shaded ? 27 : 18, 9, 9),
              icon: shaded ? Icons.unfold_more : Icons.unfold_less,
              onPressed: onToggleShade)),
      _at(
          264,
          3,
          9,
          9,
          _SkinButton(
              label: 'Close player',
              image: s?.titleBar,
              normal: _r(18, 0, 9, 9),
              pressed: _r(18, 9, 9, 9),
              icon: Icons.close,
              onPressed: onClose)),
    ];
    if (shaded) {
      children.addAll([
        _at(18, 4, 105, 6, _trackTitle(s, title)),
        _at(127, 4, 38, 6,
            _TextPixels(image: s?.text, text: live ? 'LIVE' : _time(time))),
        for (var i = 0; i < 5; i++)
          _at(
              169 + i * 9.0,
              2,
              9,
              10,
              _SkinButton(
                  label: labels[i],
                  icon: icons[i],
                  transparent: s != null,
                  onPressed: transports[i])),
        _at(
            215,
            2,
            10,
            10,
            _SkinButton(
                label: 'Open media: files, folder, stream or playlist',
                icon: Icons.eject,
                transparent: s != null,
                onPressed: onOpenSources)),
        _at(
            226,
            4,
            17,
            7,
            _PixelSlider(
                interactionIdentity: (
                  seekIdentity,
                  playback == 'stopped' || playback == 'ended'
                ),
                label: 'Seek',
                commitOnRelease: true,
                semanticValue: live
                    ? 'Live stream; seeking unavailable'
                    : duration <= Duration.zero
                        ? 'Duration unknown; seeking unavailable'
                        : null,
                value: progress,
                image: s?.titleBar,
                background: _r(0, 36, 17, 7),
                thumb: _r(20, 36, 3, 7),
                activeThumb: _r(20, 36, 3, 7),
                thumbSize: const Size(3, 7),
                enabled: !live && duration > Duration.zero,
                onChanged: (v) => onSeek(Duration(
                    milliseconds: (duration.inMilliseconds * v).round())))),
      ]);
    } else {
      children.addAll([
        if (visualizer != null) _at(24, 43, 75, 16, visualizer!),
        _at(111, 27, 154, 6,
            _trackTitle(s, title.isEmpty ? 'CROSSAMP' : title)),
        if (live)
          _at(
              38,
              26,
              62,
              13,
              ColoredBox(
                  color: s == null ? _black : _skinDisplayBackground,
                  child: Center(
                      child: _TextPixels(image: s?.text, text: 'LIVE')))),
        _at(
            38,
            26,
            62,
            13,
            _SkinButton(
                label: live
                    ? 'Live stream'
                    : '${remaining && duration > Duration.zero ? 'Remaining' : 'Elapsed'} time ${_time(time)}',
                transparent: true,
                onPressed: onToggleTime)),
        _at(
            107,
            57,
            68,
            13,
            _PixelSlider(
                label: 'Volume',
                value: volume,
                image: s?.volume,
                background: ClassicSprites.volumeFrame(volume),
                thumb: _r(15, 422, 14, 11),
                activeThumb: _r(0, 422, 14, 11),
                thumbSize: const Size(14, 11),
                travel: 51,
                onChanged: onVolumeChanged)),
        _at(
            177,
            57,
            38,
            13,
            _PixelSlider(
                label: 'Balance',
                value: (balance.clamp(-1.0, 1.0) + 1) / 2,
                image: s?.balance,
                background: _r(9, 0, 38, 13),
                thumb: _r(15, 422, 14, 11),
                activeThumb: _r(0, 422, 14, 11),
                thumbSize: const Size(14, 11),
                enabled: onBalanceChanged != null,
                formatValue: (v) {
                  final amount = (v * 2 - 1);
                  return amount.abs() < .001
                      ? 'Center; double-click to center'
                      : '${(amount.abs() * 100).round()}% ${amount < 0 ? 'left' : 'right'}; double-click to center';
                },
                onDoubleTap: onBalanceChanged == null
                    ? null
                    : () => onBalanceChanged!(0),
                onChanged: (v) => onBalanceChanged?.call(v * 2 - 1))),
        // Classic MAIN.BMP already contains the unit labels. Only overwrite
        // the three bitrate glyphs and two integer-kHz glyphs, not those labels.
        _at(111, 43, 15, 6,
            _sourceValue(s, 'Source bitrate', bitrateKbps, 'kbps', 3)),
        _at(156, 43, 10, 6,
            _sourceValue(s, 'Source sample rate', sampleRate, 'kHz', 2)),
        _at(212, 41, 27, 12, _channelIndicator('Mono', 1)),
        _at(239, 41, 29, 12, _channelIndicator('Stereo', 2)),
        _at(
            219,
            58,
            23,
            12,
            _SkinButton(
                label: 'Equalizer',
                image: s?.shufRep,
                normal: _r(0, eqVisible ? 73 : 61, 23, 12),
                pressed: _r(46, eqVisible ? 73 : 61, 23, 12),
                text: 'EQ',
                selected: eqVisible,
                onPressed: onToggleEq)),
        _at(
            s == null ? 243 : 242,
            58,
            23,
            12,
            _SkinButton(
                label: 'Playlist',
                image: s?.shufRep,
                normal: _r(23, playlistVisible ? 73 : 61, 23, 12),
                pressed: _r(69, playlistVisible ? 73 : 61, 23, 12),
                text: 'PL',
                selected: playlistVisible,
                onPressed: onTogglePlaylist)),
        _at(
            16,
            72,
            248,
            10,
            _PixelSlider(
                interactionIdentity: (
                  seekIdentity,
                  playback == 'stopped' || playback == 'ended'
                ),
                label: 'Seek',
                commitOnRelease: true,
                semanticValue: live
                    ? 'Live stream; seeking unavailable'
                    : duration <= Duration.zero
                        ? 'Duration unknown; seeking unavailable'
                        : null,
                value: progress,
                image: s?.posBar,
                background: _r(0, 0, 248, 10),
                thumb: _r(248, 0, 29, 10),
                activeThumb: _r(278, 0, 29, 10),
                thumbSize: const Size(29, 10),
                enabled: !live && duration > Duration.zero,
                onChanged: (v) => onSeek(Duration(
                    milliseconds: (duration.inMilliseconds * v).round())))),
        for (var i = 0; i < 5; i++)
          _at(
              16 + i * 23.0,
              88,
              i == 4 ? 22 : 23,
              18,
              _SkinButton(
                  label: labels[i],
                  image: s?.cbuttons,
                  normal: ClassicSprites.transport(i),
                  pressed: ClassicSprites.transport(i, pressed: true),
                  icon: icons[i],
                  primary: i == 1,
                  onPressed: transports[i])),
        _at(
            136,
            89,
            22,
            16,
            _SkinButton(
                label: 'Open media: files, folder, stream or playlist',
                image: s?.cbuttons,
                normal: _r(114, 0, 22, 16),
                pressed: _r(114, 16, 22, 16),
                icon: Icons.eject,
                onPressed: onOpenSources)),
        _at(
            164,
            89,
            47,
            15,
            _SkinButton(
                label: 'Shuffle',
                image: s?.shufRep,
                normal: _r(28, shuffle ? 30 : 0, 47, 15),
                pressed: _r(28, shuffle ? 45 : 15, 47, 15),
                text: 'SHUFFLE',
                selected: shuffle,
                onPressed: onToggleShuffle)),
        _at(
            s == null ? 212 : 210,
            89,
            28,
            15,
            _SkinButton(
                label: 'Repeat',
                image: s?.shufRep,
                normal: _r(0, repeat ? 30 : 0, 28, 15),
                pressed: _r(0, repeat ? 45 : 15, 28, 15),
                icon: Icons.repeat,
                selected: repeat,
                onPressed: onToggleRepeat)),
        if (s == null)
          _at(
              246,
              87,
              20,
              20,
              Image.asset('assets/branding/crossamp-mark.png',
                  semanticLabel: 'CrossAmp Signal gate',
                  filterQuality: FilterQuality.medium)),
      ]);
    }
    return SizedBox(
        width: 275,
        height: shaded ? 14 : 116,
        child: ClipRect(child: Stack(children: children)));
  }

  Widget _sourceValue(SkinImageCache? skin, String label, int? value,
      String unit, int columns) {
    final known = value != null && value > 0;
    final number = !known
        ? '--'
        : unit == 'kHz'
            ? (value / 1000)
                .toStringAsFixed(3)
                .replaceFirst(RegExp(r'\.?0+$'), '')
            : '$value';
    final description = known ? '$number $unit' : 'Unknown';
    final compact = known && unit == 'kHz' ? '${value ~/ 1000}' : number;
    // A high-rate source must not be silently clipped to a different number.
    // Preserve the complete value in tooltip/semantics and mark field overflow.
    final display =
        compact.length > columns ? List.filled(columns, '+').join() : compact;
    return Tooltip(
        message: '$label: $description',
        child: Semantics(
            label: label,
            value: description,
            child: ColoredBox(
                color: skin == null ? _black : _skinDisplayBackground,
                child: _TextPixels(image: skin?.text, text: display))));
  }

  Widget _channelIndicator(String label, int count) {
    final known = channels != null && channels! > 0;
    final active = channels == count;
    final description = !known
        ? 'Source channels unknown'
        : '$channels source channel${channels == 1 ? '' : 's'}; ${active ? 'active' : 'inactive'}';
    return Tooltip(
        message: '$label indicator: $description',
        child: Semantics(
            label: '$label source indicator',
            value: description,
            child: skin != null
                ? const SizedBox.expand()
                : Center(
                    child: Text(label.toUpperCase(),
                        style: _small.copyWith(
                            fontSize: 6, color: active ? _green : _silver)))));
  }
}

class _MainPainter extends CustomPainter {
  const _MainPainter(this.skin, this.shaded, this.playback, this.time,
      this.remaining, this.channels);
  final SkinImageCache? skin;
  final bool shaded, remaining;
  final String playback;
  final Duration time;
  final int? channels;
  @override
  void paint(Canvas canvas, Size size) {
    final s = skin;
    if (s != null) {
      if (!shaded) {
        paintSprite(canvas, s.mainBmp, _r(0, 0, 275, 116), _r(0, 0, 275, 116));
      }
      paintSprite(
          canvas,
          s.titleBar,
          shaded ? ClassicSprites.shadeTitle : ClassicSprites.title,
          _r(0, 0, 275, 14));
      if (shaded) return;
      paintSprite(canvas, s.titleBar, _r(304, 0, 8, 43), _r(10, 22, 8, 43));
      final p = playback.toLowerCase();
      paintSprite(
          canvas,
          s.playPaus,
          _r(
              p.contains('playing')
                  ? 0
                  : p.contains('paused')
                      ? 9
                      : 18,
              0,
              9,
              9),
          _r(26, 28, 9, 9));
      final seconds = math.max(0, time.inSeconds);
      final digits = [
        (seconds ~/ 600) % 10,
        (seconds ~/ 60) % 10,
        (seconds % 60) ~/ 10,
        seconds % 10
      ];
      for (var i = 0; i < 4; i++) {
        paintSprite(canvas, s.numbers, ClassicSprites.digit(digits[i]),
            _r(ClassicSprites.digitPositions[i], 26, 9, 13));
      }
      paintSprite(
          canvas, s.numbers, _r(remaining ? 20 : 9, 6, 5, 1), _r(38, 32, 5, 1));
      paintSprite(canvas, s.monoster, _r(29, channels == 1 ? 0 : 12, 27, 12),
          _r(212, 41, 27, 12));
      paintSprite(canvas, s.monoster, _r(0, channels == 2 ? 0 : 12, 29, 12),
          _r(239, 41, 29, 12));
    } else {
      _frame(canvas, Offset.zero & size);
      _fallbackTitle(canvas, size.width, 'CROSSAMP');
      if (shaded) return;
      canvas.drawRect(_r(23, 23, 78, 39), Paint()..color = _black);
      canvas.drawRect(_r(110, 24, 155, 12), Paint()..color = _black);
      _label(
          canvas, '${remaining ? '-' : ''}${_time(time)}', const Offset(37, 26),
          color: _green, fontSize: 15);
      _label(canvas, playback.toUpperCase(), const Offset(25, 48),
          color: _green, fontSize: 7);
      _label(canvas, 'VOLUME', const Offset(110, 50), fontSize: 6);
      _label(canvas, 'kbps', const Offset(128, 43), fontSize: 6);
      _label(canvas, 'kHz', const Offset(168, 43), fontSize: 6);
    }
  }

  @override
  bool shouldRepaint(_MainPainter old) =>
      old.skin != skin ||
      old.shaded != shaded ||
      old.playback != playback ||
      old.time != time ||
      old.remaining != remaining ||
      old.channels != channels;
}

class ClassicEqualizerPanel extends StatelessWidget {
  const ClassicEqualizerPanel(
      {super.key,
      this.skin,
      required this.bands,
      required this.preamp,
      required this.enabled,
      required this.shaded,
      required this.onDrag,
      required this.onClose,
      required this.onToggleShade,
      required this.onReset,
      required this.onEnabledChanged,
      required this.onPreampChanged,
      required this.onBandChanged,
      this.presets = const [],
      this.activePreset = 'Custom',
      this.onApplyPreset,
      this.onSavePreset,
      this.onDeletePreset});
  final SkinImageCache? skin;
  final List<double> bands;
  final double preamp;
  final bool enabled, shaded;
  final VoidCallback onDrag, onClose, onToggleShade, onReset;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<double> onPreampChanged;
  final void Function(int, double) onBandChanged;
  final List<String> presets;
  final String activePreset;
  final Future<void> Function(String)? onApplyPreset;
  final Future<void> Function(String, bool)? onSavePreset;
  final Future<void> Function(String)? onDeletePreset;
  static const frequencies = [
    '60',
    '170',
    '310',
    '600',
    '1K',
    '3K',
    '6K',
    '12K',
    '14K',
    '16K'
  ];

  Future<void> _savePreset(BuildContext context) async {
    var entered =
        presets.any((name) => name == activePreset) ? activePreset : '';
    final name = await showDialog<String>(
        context: context,
        builder: (context) => Dialog(
            insetPadding: const EdgeInsets.all(4),
            child: Padding(
                padding: const EdgeInsets.all(4),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Save EQ preset',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.bold))),
                  const SizedBox(height: 2),
                  SizedBox(
                      height: 32,
                      child: TextFormField(
                          key: const Key('eq-preset-name'),
                          initialValue: entered,
                          autofocus: true,
                          maxLength: 64,
                          style: const TextStyle(fontSize: 11),
                          decoration: const InputDecoration(
                              isDense: true,
                              counterText: '',
                              contentPadding: EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 7),
                              hintText: 'Preset name'),
                          onChanged: (value) => entered = value,
                          onFieldSubmitted: (value) =>
                              Navigator.pop(context, value.trim()))),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TextButton(
                        style: _compactDialogButtonStyle(),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel')),
                    FilledButton(
                        style: _compactDialogButtonStyle(),
                        onPressed: () => Navigator.pop(context, entered.trim()),
                        child: const Text('Save'))
                  ])
                ]))));
    if (name == null || name.isEmpty || !context.mounted) return;
    final existing =
        presets.any((preset) => preset.toLowerCase() == name.toLowerCase());
    if (existing) {
      final overwrite = await showDialog<bool>(
              context: context,
              builder: (context) => _compactConfirmDialog(
                  context,
                  'Replace EQ preset?',
                  'A preset named "$name" already exists.',
                  'Replace')) ??
          false;
      if (!overwrite) return;
    }
    await onSavePreset?.call(name, existing);
  }

  Future<void> _deletePreset(BuildContext context) async {
    if (!presets.contains(activePreset)) return;
    final remove = await showDialog<bool>(
            context: context,
            builder: (context) => _compactConfirmDialog(context,
                'Delete EQ preset?', 'Delete "$activePreset"?', 'Delete')) ??
        false;
    if (remove) await onDeletePreset?.call(activePreset);
  }

  Widget _presetMenu(BuildContext context) => PopupMenuButton<String>(
      key: const Key('eq-preset-menu'),
      tooltip: 'EQ presets: $activePreset',
      padding: EdgeInsets.zero,
      menuPadding: EdgeInsets.zero,
      onSelected: (value) async {
        if (value == '_save') {
          await _savePreset(context);
        } else if (value == '_delete') {
          await _deletePreset(context);
        } else if (value == 'Flat' && onApplyPreset == null) {
          onReset();
        } else {
          await onApplyPreset?.call(value);
        }
      },
      itemBuilder: (context) => [
            PopupMenuItem<String>(
                value: 'Flat',
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text('${activePreset == 'Flat' ? '✓ ' : '  '}Flat',
                    style: const TextStyle(fontSize: 10))),
            for (final name in presets)
              PopupMenuItem<String>(
                  value: name,
                  height: 22,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('${activePreset == name ? '✓ ' : '  '}$name',
                      style: const TextStyle(fontSize: 10))),
            const PopupMenuDivider(height: 2),
            if (onSavePreset != null)
              const PopupMenuItem<String>(
                  value: '_save',
                  height: 22,
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Text('Save current…', style: TextStyle(fontSize: 10))),
            if (onDeletePreset != null && presets.contains(activePreset))
              PopupMenuItem<String>(
                  value: '_delete',
                  height: 22,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('Delete $activePreset…',
                      style: const TextStyle(fontSize: 10))),
          ],
      child: skin != null
          ? SpriteImage(image: skin!.eqMain, source: _r(224, 164, 44, 12))
          : CustomPaint(
              painter: const _ButtonPainter(false, false),
              child: const Center(
                  child: Text('PRESETS',
                      maxLines: 1,
                      style:
                          TextStyle(fontSize: 6, color: CrossAmpTheme.text)))));

  ButtonStyle _compactDialogButtonStyle() => TextButton.styleFrom(
      minimumSize: const Size(0, 24),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 10));

  Widget _compactConfirmDialog(
          BuildContext context, String title, String message, String action) =>
      Dialog(
          insetPadding: const EdgeInsets.all(4),
          child: Padding(
              padding: const EdgeInsets.all(5),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Align(
                    alignment: Alignment.centerLeft,
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold))),
                Align(
                    alignment: Alignment.centerLeft,
                    child: Text(message, style: const TextStyle(fontSize: 10))),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(
                      style: _compactDialogButtonStyle(),
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      style: _compactDialogButtonStyle(),
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(action))
                ])
              ])));

  @override
  Widget build(BuildContext context) {
    final s = skin;
    Widget band(String label, double value, ValueChanged<double> changed) =>
        _PixelSlider(
            label: label,
            value: (12 - value.clamp(-12, 12)) / 24,
            vertical: true,
            image: s?.eqMain,
            background: ClassicSprites.eqFrame(value),
            thumb: _r(0, 164, 11, 11),
            activeThumb: _r(0, 176, 11, 11),
            thumbSize: const Size(11, 11),
            travel: 51,
            onChanged: (v) => changed(12 - v * 24),
            semanticValue: '${value.toStringAsFixed(1)} dB');
    return SizedBox(
        width: 275,
        height: shaded ? 14 : 116,
        child: ClipRect(
            child: Stack(children: [
          Positioned.fill(
              child:
                  CustomPaint(painter: _EqPainter(s, shaded, bands, preamp))),
          _at(
              0,
              0,
              275,
              14,
              _DragBar(
                  label: 'Move equalizer',
                  onDrag: onDrag,
                  onDoubleTap: onToggleShade)),
          _at(
              254,
              3,
              9,
              9,
              _SkinButton(
                  label: shaded ? 'Expand equalizer' : 'Shade equalizer',
                  icon: shaded ? Icons.unfold_more : Icons.unfold_less,
                  transparent: s != null,
                  onPressed: onToggleShade)),
          _at(
              264,
              3,
              9,
              9,
              _SkinButton(
                  label: 'Close equalizer',
                  image: s?.eqMain,
                  normal: _r(0, 116, 9, 9),
                  pressed: _r(0, 125, 9, 9),
                  icon: Icons.close,
                  onPressed: onClose)),
          if (!shaded) ...[
            _at(
                14,
                18,
                26,
                12,
                _SkinButton(
                    label: 'Enable equalizer',
                    image: s?.eqMain,
                    normal: _r(enabled ? 69 : 10, 119, 26, 12),
                    pressed: _r(enabled ? 187 : 128, 119, 26, 12),
                    text: 'ON',
                    selected: enabled,
                    onPressed: () => onEnabledChanged(!enabled))),
            _at(
                40,
                18,
                32,
                12,
                _SkinButton(
                    label:
                        'Automatic per-track EQ presets are not available yet',
                    image: s?.eqMain,
                    normal: _r(36, 119, 32, 12),
                    text: 'AUTO')),
            _at(217, 18, 44, 12, _presetMenu(context)),
            _at(21, 38, 14, 63, band('Preamp', preamp, onPreampChanged)),
            for (var i = 0; i < 10; i++)
              _at(
                  78 + i * 18.0,
                  38,
                  14,
                  63,
                  band('${frequencies[i]} Hz', i < bands.length ? bands[i] : 0,
                      (v) => onBandChanged(i, v))),
          ],
        ])));
  }
}

class _EqPainter extends CustomPainter {
  const _EqPainter(this.skin, this.shaded, this.bands, this.preamp);
  final SkinImageCache? skin;
  final bool shaded;
  final List<double> bands;
  final double preamp;
  @override
  void paint(Canvas canvas, Size size) {
    final s = skin;
    if (s != null) {
      if (!shaded) {
        paintSprite(canvas, s.eqMain, _r(0, 0, 275, 116), _r(0, 0, 275, 116));
      }
      paintSprite(canvas, s.eqMain, _r(0, 134, 275, 14), _r(0, 0, 275, 14));
      if (shaded) return;
      paintSprite(canvas, s.eqMain, _r(36, 119, 32, 12), _r(40, 18, 32, 12));
      paintSprite(canvas, s.eqMain, _r(0, 294, 113, 19), _r(86, 17, 113, 19));
      paintSprite(canvas, s.eqMain, _r(0, 314, 113, 1),
          _r(86, 26 - preamp.clamp(-12, 12) * .65, 113, 1));
    } else {
      _frame(canvas, Offset.zero & size);
      _fallbackTitle(canvas, 275, 'CROSSAMP EQUALIZER');
      if (shaded) return;
      canvas.drawRect(_r(86, 17, 113, 19), Paint()..color = _black);
      _label(canvas, '+12', const Offset(45, 37), fontSize: 7);
      _label(canvas, '0 dB', const Offset(45, 65), fontSize: 7);
      _label(canvas, '-12', const Offset(45, 94), fontSize: 7);
      _label(canvas, 'PRE', const Offset(19, 105), fontSize: 7);
      for (var i = 0; i < 10; i++) {
        _label(canvas, ClassicEqualizerPanel.frequencies[i],
            Offset(77 + i * 18.0, 105),
            fontSize: 6);
      }
    }
    canvas.save();
    canvas.clipRect(_r(86, 17, 113, 19));
    for (var x = 0; x < 113; x++) {
      final band = x * 9 / 112;
      final i = band.floor().clamp(0, 8);
      final t = band - i;
      final a = i < bands.length ? bands[i] : 0;
      final b = i + 1 < bands.length ? bands[i + 1] : 0;
      final y =
          (9 - (a + (b - a) * t).clamp(-12, 12) * .65).round().clamp(0, 18);
      if (s != null) {
        paintSprite(canvas, s.eqMain, _r(115, 294 + y.toDouble(), 1, 1),
            _r(86 + x.toDouble(), 17 + y.toDouble(), 1, 1));
      } else {
        canvas.drawRect(_r(86 + x.toDouble(), 17 + y.toDouble(), 1, 1),
            Paint()..color = _green);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EqPainter old) => true;
}

class PlaylistEntryView {
  const PlaylistEntryView({required this.title, this.duration, this.id});
  final String title;
  final Duration? duration;

  /// A persistent queue-occurrence ID is preferred. Repeated source IDs are
  /// distinguished by occurrence and invalidated when removal is ambiguous.
  final String? id;
}

typedef _PlaylistIdentity = (String?, String?, Duration?);
typedef _PlaylistKey = (_PlaylistIdentity, int);

class ClassicPlaylistPanel extends StatefulWidget {
  const ClassicPlaylistPanel(
      {super.key,
      this.skin,
      required this.entries,
      required this.currentIndex,
      required this.shaded,
      required this.onDrag,
      required this.onClose,
      required this.onToggleShade,
      required this.onAddFiles,
      required this.onAddFolder,
      this.onAddStream,
      required this.onClear,
      required this.onPlayIndex,
      required this.onRemoveIndex,
      required this.onReorder,
      this.onRemoveIndices,
      this.onResize,
      this.onResizeStart,
      this.onResizeUpdate,
      this.onResizeEnd,
      this.onLoadPlaylist,
      this.onSavePlaylist});
  final SkinImageCache? skin;
  final List<PlaylistEntryView> entries;
  final int currentIndex;
  final bool shaded;
  final VoidCallback onDrag,
      onClose,
      onToggleShade,
      onAddFiles,
      onAddFolder,
      onClear;
  final ValueChanged<int> onPlayIndex, onRemoveIndex;
  final VoidCallback? onAddStream;
  final VoidCallback? onResize, onLoadPlaylist, onSavePlaylist;

  /// Global Flutter-view logical coordinates, including movement before drag
  /// recognition. The caller owns native-window size and screen conversion.
  final ValueChanged<Offset>? onResizeStart, onResizeUpdate;
  final VoidCallback? onResizeEnd;
  final ValueChanged<List<int>>? onRemoveIndices;
  final void Function(int, int) onReorder;
  @override
  State<ClassicPlaylistPanel> createState() => _ClassicPlaylistPanelState();
}

class _ClassicPlaylistPanelState extends State<ClassicPlaylistPanel> {
  void _refreshScrollMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    _keys = _entryKeys(widget.entries);
    _refreshScrollMetrics();
  }

  @override
  void didUpdateWidget(ClassicPlaylistPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextKeys = _entryKeys(widget.entries);
    final nextKeySet = nextKeys.toSet();
    final previousFocusIndex = _focused == null ? -1 : _keys.indexOf(_focused!);
    final oldCounts = _identityCounts(_entryKeys(oldWidget.entries));
    final nextCounts = _identityCounts(nextKeys);
    bool retained(_PlaylistKey key) =>
        nextKeySet.contains(key) &&
        !((oldCounts[key.$1] ?? 0) != (nextCounts[key.$1] ?? 0) &&
            math.max(oldCounts[key.$1] ?? 0, nextCounts[key.$1] ?? 0) > 1);
    _selected.removeWhere((key) => !retained(key));
    if (_focused != null && !retained(_focused!)) _focused = null;
    if (_anchor != null && !retained(_anchor!)) _anchor = null;
    _keys = nextKeys;
    if (_focused != null && _keys.indexOf(_focused!) != previousFocusIndex) {
      _showFocusedRow();
    }
    if (widget.entries.length != oldWidget.entries.length ||
        widget.shaded != oldWidget.shaded) {
      _refreshScrollMetrics();
    }
  }

  final _scroll = ScrollController();
  final _focusNode = FocusNode(debugLabel: 'Playlist');
  final Set<_PlaylistKey> _selected = {};
  late List<_PlaylistKey> _keys;
  _PlaylistKey? _focused, _anchor;
  Size? _layoutSize;
  int? _resizePointer;
  Offset? _resizePosition;
  static const _rowHeight = 13.0;

  bool get _pointerResizeEnabled =>
      widget.onResizeStart != null ||
      widget.onResizeUpdate != null ||
      widget.onResizeEnd != null;

  void _startResize(PointerDownEvent event) {
    if (_resizePointer != null || (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    _resizePointer = event.pointer;
    _resizePosition = event.position;
    widget.onResizeStart?.call(event.position);
  }

  void _updateResize(PointerMoveEvent event) {
    if (event.pointer != _resizePointer) return;
    _resizePosition = event.position;
    widget.onResizeUpdate?.call(event.position);
  }

  void _endResize(PointerUpEvent event) {
    if (event.pointer != _resizePointer) return;
    if (_resizePosition != event.position) {
      widget.onResizeUpdate?.call(event.position);
    }
    _finishResize();
  }

  void _cancelResize(PointerCancelEvent event) {
    if (event.pointer == _resizePointer) _finishResize();
  }

  void _finishResize() {
    _resizePointer = null;
    _resizePosition = null;
    widget.onResizeEnd?.call();
  }

  Widget _resizeGrip(SkinImageCache? skin) {
    final indicator = skin != null
        ? const SizedBox.expand()
        : const Align(
            alignment: Alignment.bottomRight,
            child: Icon(Icons.south_east, size: 13, color: _silver));
    return Tooltip(
        message: 'Resize playlist',
        child: Semantics(
            label: 'Resize playlist',
            child: MouseRegion(
                cursor: SystemMouseCursors.resizeDownRight,
                child: _pointerResizeEnabled
                    ? Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _startResize,
                        onPointerMove: _updateResize,
                        onPointerUp: _endResize,
                        onPointerCancel: _cancelResize,
                        child: indicator)
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (_) => widget.onResize?.call(),
                        child: indicator))));
  }

  List<_PlaylistKey> _entryKeys(List<PlaylistEntryView> entries) {
    final occurrences = <_PlaylistIdentity, int>{};
    return entries.map((entry) {
      final _PlaylistIdentity identity = entry.id != null
          ? (entry.id, null, null)
          : (null, entry.title, entry.duration);
      final occurrence = occurrences[identity] ?? 0;
      occurrences[identity] = occurrence + 1;
      return (identity, occurrence);
    }).toList();
  }

  Map<_PlaylistIdentity, int> _identityCounts(List<_PlaylistKey> keys) {
    final result = <_PlaylistIdentity, int>{};
    for (final key in keys) {
      result.update(key.$1, (count) => count + 1, ifAbsent: () => 1);
    }
    return result;
  }

  int get _focusIndex {
    final focused = _focused == null ? -1 : _keys.indexOf(_focused!);
    return focused >= 0
        ? focused
        : widget.currentIndex >= 0 && widget.currentIndex < _keys.length
            ? widget.currentIndex
            : 0;
  }

  List<int> get _selectedIndices => [
        for (var i = 0; i < _keys.length; i++)
          if (_selected.contains(_keys[i])) i
      ];

  void _showFocusedRow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _keys.isEmpty) return;
      final position = _scroll.position;
      if (!position.hasContentDimensions) return;
      final top = _focusIndex * _rowHeight;
      final bottom = top + _rowHeight;
      final target = top < position.pixels
          ? top
          : bottom > position.pixels + position.viewportDimension
              ? bottom - position.viewportDimension
              : position.pixels;
      _scroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    });
  }

  void _selectIndex(int index,
      {bool range = false, bool toggle = false, bool focusOnly = false}) {
    if (index < 0 || index >= _keys.length) return;
    setState(() {
      final key = _keys[index];
      if (range) {
        final anchorIndex =
            _anchor == null ? _focusIndex : _keys.indexOf(_anchor!);
        final anchor = anchorIndex < 0 ? index : anchorIndex;
        _anchor = _keys[anchor];
        if (!toggle) _selected.clear();
        for (var i = math.min(anchor, index);
            i <= math.max(anchor, index);
            i++) {
          _selected.add(_keys[i]);
        }
      } else if (!focusOnly) {
        if (toggle) {
          if (!_selected.remove(key)) _selected.add(key);
        } else {
          _selected
            ..clear()
            ..add(key);
        }
        _anchor = key;
      }
      _focused = key;
    });
    _focusNode.requestFocus();
    _showFocusedRow();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final control = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (control && event.logicalKey == LogicalKeyboardKey.keyA) {
      setState(() {
        _selected.addAll(_keys);
        if (_keys.isNotEmpty) _focused ??= _keys[_focusIndex];
      });
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.delete) {
      _remove();
      return KeyEventResult.handled;
    }
    if (_keys.isEmpty) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      widget.onPlayIndex(_focusIndex);
      return KeyEventResult.handled;
    }
    final page = _scroll.hasClients
        ? math.max(1, (_scroll.position.viewportDimension / _rowHeight).floor())
        : 1;
    final int target;
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      target = _focusIndex - 1;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      target = _focusIndex + 1;
    } else if (event.logicalKey == LogicalKeyboardKey.home) {
      target = 0;
    } else if (event.logicalKey == LogicalKeyboardKey.end) {
      target = _keys.length - 1;
    } else if (event.logicalKey == LogicalKeyboardKey.pageUp) {
      target = _focusIndex - page;
    } else if (event.logicalKey == LogicalKeyboardKey.pageDown) {
      target = _focusIndex + page;
    } else {
      return KeyEventResult.ignored;
    }
    _selectIndex(target.clamp(0, _keys.length - 1),
        range: keyboard.isShiftPressed,
        toggle: control,
        focusOnly: control && !keyboard.isShiftPressed);
    return KeyEventResult.handled;
  }

  void _reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _keys.length) return;
    final target = newIndex > oldIndex ? newIndex - 1 : newIndex;
    if (target < 0 || target >= _keys.length || target == oldIndex) return;
    final reorderedKeys = List<_PlaylistKey>.of(_keys);
    reorderedKeys.insert(target, reorderedKeys.removeAt(oldIndex));
    final reorderedEntries = List<PlaylistEntryView>.of(widget.entries);
    reorderedEntries.insert(target, reorderedEntries.removeAt(oldIndex));
    final nextKeys = _entryKeys(reorderedEntries);
    final remap = <_PlaylistKey, _PlaylistKey>{
      for (var i = 0; i < nextKeys.length; i++) reorderedKeys[i]: nextKeys[i]
    };
    setState(() {
      final selected = _selected.map((key) => remap[key]!).toList();
      _selected
        ..clear()
        ..addAll(selected);
      _focused = remap[_focused];
      _anchor = remap[_anchor];
      _keys = nextKeys;
    });
    widget.onReorder(oldIndex, newIndex);
    _showFocusedRow();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _menu(
      BuildContext anchor, List<(String, VoidCallback)> items) async {
    final box = anchor.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final point = box.localToGlobal(Offset.zero, ancestor: overlay);
    final result = await showMenu<int>(
        context: context,
        position:
            RelativeRect.fromRect(point & box.size, Offset.zero & overlay.size),
        items: [
          for (var i = 0; i < items.length; i++)
            PopupMenuItem(
                value: i,
                height: 30,
                child: Text(items[i].$1, style: const TextStyle(fontSize: 12)))
        ]);
    if (result != null && mounted) items[result].$2();
  }

  void _remove() {
    final indices = _selectedIndices;
    if (indices.isEmpty) return;
    if (widget.onRemoveIndices != null) {
      widget.onRemoveIndices!(indices);
    } else {
      for (final index in indices.reversed) {
        widget.onRemoveIndex(index);
      }
    }
    setState(() {
      _selected.clear();
      _focused = null;
      _anchor = null;
    });
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final w = math.max(
            275.0, constraints.hasBoundedWidth ? constraints.maxWidth : 275.0);
        final h = widget.shaded
            ? 14.0
            : math.max(116.0,
                constraints.hasBoundedHeight ? constraints.maxHeight : 232.0);
        final layoutSize = Size(w, h);
        if (_layoutSize != layoutSize) {
          _layoutSize = layoutSize;
          _refreshScrollMetrics();
          if (_focused != null && !widget.shaded) _showFocusedRow();
        }
        final s = widget.skin;
        final current = widget.currentIndex >= 0 &&
                widget.currentIndex < widget.entries.length
            ? widget.entries[widget.currentIndex]
            : null;
        Widget menuButton(double x, String label,
                List<(String, VoidCallback)> items, String fallback) =>
            _at(
                x,
                h - 30,
                22,
                18,
                Builder(
                    builder: (anchor) => _SkinButton(
                        label: label,
                        text: fallback,
                        transparent: s != null,
                        onPressed: () => _menu(anchor, items))));
        return SizedBox(
            width: w,
            height: h,
            child: ClipRect(
                child: Stack(children: [
              Positioned.fill(
                  child:
                      CustomPaint(painter: _PlaylistPainter(s, widget.shaded))),
              _at(
                  0,
                  0,
                  w,
                  widget.shaded ? 14 : 20,
                  _DragBar(
                      label: 'Move playlist',
                      onDrag: widget.onDrag,
                      onDoubleTap: widget.onToggleShade)),
              _at(
                  w - 21,
                  widget.shaded || s == null ? 3 : 5,
                  9,
                  9,
                  _SkinButton(
                      label:
                          widget.shaded ? 'Expand playlist' : 'Shade playlist',
                      image: s?.pledit,
                      normal: null,
                      pressed: _r(widget.shaded ? 150 : 62, 42, 9, 9),
                      icon:
                          widget.shaded ? Icons.unfold_more : Icons.unfold_less,
                      transparent: s != null,
                      onPressed: widget.onToggleShade)),
              _at(
                  w - 11,
                  widget.shaded || s == null ? 3 : 5,
                  9,
                  9,
                  _SkinButton(
                      label: 'Close playlist',
                      image: s?.pledit,
                      normal: null,
                      pressed: _r(52, 42, 9, 9),
                      icon: Icons.close,
                      transparent: s != null,
                      onPressed: widget.onClose)),
              if (widget.shaded)
                _at(
                    5,
                    4,
                    w - 36,
                    6,
                    _Marquee(
                        image: s?.text, text: current?.title ?? 'PLAYLIST')),
              if (!widget.shaded) ...[
                Positioned(
                    left: 12,
                    top: 20,
                    right: 20,
                    bottom: 38,
                    child: ColoredBox(
                        color: s?.playlistBackground ?? _black,
                        child: Focus(
                          focusNode: _focusNode,
                          onKeyEvent: _onKey,
                          onFocusChange: (_) => setState(() {}),
                          child: widget.entries.isEmpty
                              ? Center(
                                  child: Text('Add files to begin',
                                      style: _small.copyWith(
                                          color: s?.playlistNormal ?? _green)))
                              : ReorderableListView.builder(
                                  scrollController: _scroll,
                                  padding: EdgeInsets.zero,
                                  itemExtent: _rowHeight,
                                  buildDefaultDragHandles: false,
                                  itemCount: widget.entries.length,
                                  onReorder: _reorder,
                                  proxyDecorator: (child, index, animation) =>
                                      Material(
                                          color:
                                              s?.playlistSelectedBackground ??
                                                  CrossAmpTheme.selected,
                                          child: child),
                                  itemBuilder: (context, index) {
                                    final entry = widget.entries[index];
                                    final playing =
                                        index == widget.currentIndex;
                                    final selected =
                                        _selected.contains(_keys[index]);
                                    final focused = _focusNode.hasFocus &&
                                        _focused == _keys[index];
                                    return ReorderableDragStartListener(
                                        key: ValueKey(_keys[index]),
                                        index: index,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () {
                                            _selectIndex(index,
                                                range: HardwareKeyboard
                                                    .instance.isShiftPressed,
                                                toggle: HardwareKeyboard
                                                        .instance
                                                        .isControlPressed ||
                                                    HardwareKeyboard.instance
                                                        .isMetaPressed);
                                          },
                                          onDoubleTap: () =>
                                              widget.onPlayIndex(index),
                                          onSecondaryTap: () {
                                            if (!selected) {
                                              _selectIndex(index);
                                            } else {
                                              setState(() =>
                                                  _focused = _keys[index]);
                                              _focusNode.requestFocus();
                                            }
                                            _menu(context, [
                                              (
                                                'Play',
                                                () => widget.onPlayIndex(index)
                                              ),
                                              ('Remove selected', _remove)
                                            ]);
                                          },
                                          child: Semantics(
                                              label:
                                                  '${index + 1}. ${entry.title}',
                                              selected: selected,
                                              button: true,
                                              onTap: () =>
                                                  widget.onPlayIndex(index),
                                              child: ColoredBox(
                                                color: selected
                                                    ? (s?.playlistSelectedBackground ??
                                                        CrossAmpTheme.selected)
                                                    : (s?.playlistBackground ??
                                                        _black),
                                                child: DecoratedBox(
                                                    decoration: BoxDecoration(
                                                        border: focused
                                                            ? Border.all(
                                                                color: s?.playlistCurrent ??
                                                                    Colors
                                                                        .white,
                                                                width: .5)
                                                            : null),
                                                    child: Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                                horizontal: 3),
                                                        child: Row(children: [
                                                          Expanded(
                                                              child: Text(
                                                                  '${index + 1}. ${entry.title}',
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .clip,
                                                                  style: _small.copyWith(
                                                                      fontSize:
                                                                          10,
                                                                      height:
                                                                          1.1,
                                                                      color: playing
                                                                          ? (s?.playlistCurrent ??
                                                                              Colors
                                                                                  .white)
                                                                          : (s?.playlistNormal ??
                                                                              _green)))),
                                                          if (entry.duration !=
                                                              null)
                                                            Text(
                                                                _time(entry
                                                                    .duration!),
                                                                style: _small.copyWith(
                                                                    fontSize:
                                                                        10,
                                                                    color: playing
                                                                        ? (s?.playlistCurrent ??
                                                                            Colors
                                                                                .white)
                                                                        : (s?.playlistNormal ??
                                                                            _green))),
                                                        ]))),
                                              )),
                                        ));
                                  },
                                ),
                        ))),
                Positioned(
                    right: 7,
                    top: 20,
                    width: 8,
                    bottom: 38,
                    child: AnimatedBuilder(
                        animation: _scroll,
                        builder: (context, child) {
                          final max = _scroll.hasClients &&
                                  _scroll.position.hasContentDimensions
                              ? _scroll.position.maxScrollExtent
                              : 0.0;
                          return _PixelSlider(
                              label: 'Scroll playlist',
                              vertical: true,
                              value: max > 0
                                  ? (_scroll.offset / max).clamp(0, 1)
                                  : 0,
                              image: s?.pledit,
                              thumb: _r(52, 53, 8, 18),
                              activeThumb: _r(61, 53, 8, 18),
                              thumbSize: const Size(8, 18),
                              enabled: max > 0,
                              onChanged: (v) {
                                if (_scroll.hasClients &&
                                    _scroll.position.hasContentDimensions) {
                                  _scroll.jumpTo(
                                      v * _scroll.position.maxScrollExtent);
                                }
                              });
                        })),
                menuButton(
                    14,
                    'Add to playlist',
                    [
                      ('Add files', widget.onAddFiles),
                      ('Add folder', widget.onAddFolder),
                      if (widget.onAddStream != null)
                        ('Add stream...', widget.onAddStream!),
                    ],
                    'ADD'),
                menuButton(
                    43,
                    'Remove from playlist',
                    [
                      ('Remove selected', _remove),
                      ('Clear playlist', widget.onClear)
                    ],
                    'REM'),
                menuButton(
                    72,
                    'Playlist selection',
                    [
                      (
                        'Select current track',
                        () {
                          _selectIndex(widget.currentIndex);
                        }
                      ),
                      (
                        'Select all',
                        () => setState(() => _selected.addAll(_keys))
                      ),
                      (
                        'Invert selection',
                        () => setState(() {
                              final inverted = _keys
                                  .where((key) => !_selected.contains(key))
                                  .toList();
                              _selected
                                ..clear()
                                ..addAll(inverted);
                            })
                      ),
                      (
                        'Clear selection',
                        () => setState(() => _selected.clear())
                      )
                    ],
                    'SEL'),
                menuButton(
                    101,
                    'Reorder focused track',
                    [
                      (
                        'Move up',
                        () {
                          final i = _focusIndex;
                          if (_keys.isNotEmpty && i > 0) {
                            _reorder(i, i - 1);
                          }
                        }
                      ),
                      (
                        'Move down',
                        () {
                          final i = _focusIndex;
                          if (_keys.isNotEmpty &&
                              i < widget.entries.length - 1) {
                            _reorder(i, i + 2);
                          }
                        }
                      ),
                    ],
                    'MISC'),
                _at(
                    w - 143,
                    h - 28,
                    75,
                    10,
                    Text('${widget.entries.length} tracks',
                        style: _small.copyWith(
                            color: s?.playlistNormal ?? _green))),
                menuButton(
                    // PLEDIT's right corner is anchored at w - 150. List Ops
                    // occupies its last 22x18 button, with a 22-pixel right gap.
                    w - 44,
                    'Playlist file options',
                    [
                      if (widget.onLoadPlaylist != null)
                        ('Load playlist…', widget.onLoadPlaylist!),
                      if (widget.onSavePlaylist != null)
                        ('Save playlist…', widget.onSavePlaylist!),
                      ('Clear playlist', widget.onClear),
                    ],
                    'LIST'),
                if (widget.onResize != null || _pointerResizeEnabled)
                  _at(w - 19, h - 19, 19, 19, _resizeGrip(s)),
              ],
            ])));
      });
}

class _PlaylistPainter extends CustomPainter {
  const _PlaylistPainter(this.skin, this.shaded);
  final SkinImageCache? skin;
  final bool shaded;
  @override
  void paint(Canvas canvas, Size size) {
    final s = skin;
    final w = size.width;
    final h = size.height;
    if (s == null) {
      _frame(canvas, Offset.zero & size);
      _fallbackTitle(canvas, w, 'CROSSAMP PLAYLIST');
      return;
    }
    void part(Rect source, Rect target) =>
        paintSprite(canvas, s.pledit, source, target);
    void tile(Rect source, Rect target) {
      canvas.save();
      canvas.clipRect(target);
      for (var y = target.top; y < target.bottom; y += source.height) {
        for (var x = target.left; x < target.right; x += source.width) {
          part(source, _r(x, y, source.width, source.height));
        }
      }
      canvas.restore();
    }

    if (shaded) {
      tile(_r(72, 57, 25, 14), _r(25, 0, w - 75, 14));
      part(_r(72, 42, 25, 14), _r(0, 0, 25, 14));
      part(_r(99, 42, 50, 14), _r(w - 50, 0, 50, 14));
      return;
    }
    canvas.drawRect(Offset.zero & size, Paint()..color = s.playlistBackground);
    tile(_r(127, 0, 25, 20), _r(25, 0, w - 50, 20));
    part(_r(0, 0, 25, 20), _r(0, 0, 25, 20));
    part(_r(26, 0, 100, 20), _r(((w - 100) / 2).floorToDouble(), 0, 100, 20));
    part(_r(153, 0, 25, 20), _r(w - 25, 0, 25, 20));
    tile(_r(0, 42, 12, 29), _r(0, 20, 12, h - 58));
    tile(_r(31, 42, 20, 29), _r(w - 20, 20, 20, h - 58));
    tile(_r(179, 0, 25, 38), _r(125, h - 38, w - 275, 38));
    part(_r(0, 72, 125, 38), _r(0, h - 38, 125, 38));
    part(_r(126, 72, 150, 38), _r(w - 150, h - 38, 150, 38));
    // PLEDIT embeds Winamp's duplicate transport/time display in its footer.
    // Rebuild that unused strip with the skin's own extension tile, preserving
    // List Ops, the track count above it and the resize corner. WSZ bytes stay
    // untouched; there are no nonfunctional playback controls on this panel.
    tile(_r(179, 20, 25, 18), _r(w - 150, h - 18, 106, 18));
  }

  @override
  bool shouldRepaint(_PlaylistPainter old) =>
      old.skin != skin || old.shaded != shaded;
}

class _DragBar extends StatelessWidget {
  const _DragBar(
      {required this.label, required this.onDrag, required this.onDoubleTap});
  final String label;
  final VoidCallback onDrag, onDoubleTap;
  @override
  Widget build(BuildContext context) => Semantics(
      label: label,
      child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => onDrag(),
          onDoubleTap: onDoubleTap));
}

class _SkinButton extends StatefulWidget {
  const _SkinButton(
      {required this.label,
      this.image,
      this.normal,
      this.pressed,
      this.text,
      this.icon,
      this.primary = false,
      this.selected = false,
      this.transparent = false,
      this.onPressed});
  final String label;
  final ui.Image? image;
  final Rect? normal, pressed;
  final String? text;
  final IconData? icon;
  final bool selected, transparent, primary;
  final VoidCallback? onPressed;
  @override
  State<_SkinButton> createState() => _SkinButtonState();
}

class _SkinButtonState extends State<_SkinButton> {
  bool _down = false, _focus = false, _hover = false;
  @override
  Widget build(BuildContext context) {
    final source = _down ? (widget.pressed ?? widget.normal) : widget.normal;
    final hasImage = widget.image != null && source != null;
    Widget child = hasImage
        ? SpriteImage(image: widget.image!, source: source)
        : widget.transparent
            ? const SizedBox.expand()
            : CustomPaint(
                painter: _ButtonPainter(_down, widget.selected,
                    primary: widget.primary,
                    hover: _hover,
                    enabled: widget.onPressed != null),
                child: Center(
                    child: widget.icon != null
                        ? LayoutBuilder(
                            builder: (context, constraints) => Icon(widget.icon,
                                size: math.max(
                                    1,
                                    math.min(14,
                                        constraints.biggest.shortestSide - 2)),
                                color: widget.onPressed == null
                                    ? CrossAmpTheme.line
                                    : widget.primary
                                        ? _panel
                                        : widget.selected
                                            ? _green
                                            : CrossAmpTheme.text))
                        : Text(widget.text ?? '',
                            maxLines: 1,
                            style: _small.copyWith(
                                fontSize: 7,
                                color: widget.onPressed == null
                                    ? CrossAmpTheme.muted.withValues(alpha: .45)
                                    : widget.selected
                                        ? _green
                                        : CrossAmpTheme.text))));
    if (_focus) {
      child = DecoratedBox(
          decoration: BoxDecoration(border: Border.all(color: Colors.white)),
          child: child);
    }
    return Tooltip(
        message: widget.label,
        waitDuration: const Duration(milliseconds: 500),
        child: Semantics(
            label: widget.label,
            button: true,
            enabled: widget.onPressed != null,
            selected: widget.selected,
            child: FocusableActionDetector(
              enabled: widget.onPressed != null,
              onShowHoverHighlight: (v) => setState(() => _hover = v),
              onShowFocusHighlight: (v) => setState(() => _focus = v),
              shortcuts: const {
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.space): ActivateIntent()
              },
              actions: {
                ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
                  widget.onPressed?.call();
                  return null;
                })
              },
              mouseCursor: widget.onPressed != null
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onPressed,
                  onTapDown: widget.onPressed == null
                      ? null
                      : (_) => setState(() => _down = true),
                  onTapUp: widget.onPressed == null
                      ? null
                      : (_) => setState(() => _down = false),
                  onTapCancel: () => setState(() => _down = false),
                  child: child),
            )));
  }
}

class _PixelSlider extends StatefulWidget {
  const _PixelSlider(
      {required this.label,
      required this.value,
      required this.thumbSize,
      required this.onChanged,
      this.image,
      this.background,
      this.thumb,
      this.activeThumb,
      this.vertical = false,
      this.enabled = true,
      this.commitOnRelease = false,
      this.interactionIdentity,
      this.travel,
      this.formatValue,
      this.onDoubleTap,
      this.semanticValue});
  final String label;
  final String? semanticValue;
  final String Function(double)? formatValue;
  final VoidCallback? onDoubleTap;
  final double value;
  final Size thumbSize;
  final ValueChanged<double> onChanged;
  final ui.Image? image;
  final Rect? background, thumb, activeThumb;
  final bool vertical, enabled;
  // A seek reopens the native decoder. Keep drag positions local so one
  // gesture sends one command through the serialized audio owner.
  final bool commitOnRelease;
  final Object? interactionIdentity;
  final double? travel;
  @override
  State<_PixelSlider> createState() => _PixelSliderState();
}

class _PixelSliderState extends State<_PixelSlider> {
  final _focusNode = FocusNode();
  @override
  void didUpdateWidget(covariant _PixelSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_down &&
        (widget.interactionIdentity != oldWidget.interactionIdentity ||
            !widget.enabled)) {
      _down = false;
      _pointer = null;
      _preview = null;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  bool _down = false;
  int? _pointer;
  double? _preview;
  double _grab = 0;
  void _start(Offset position, Size size) {
    if (!widget.enabled) return;
    final coord = widget.vertical ? position.dy : position.dx;
    final length =
        widget.vertical ? widget.thumbSize.height : widget.thumbSize.width;
    final travel = widget.travel ??
        ((widget.vertical ? size.height : size.width) - length);
    final start = widget.value.clamp(0, 1) * travel;
    _grab =
        coord >= start && coord < start + length ? coord - start : length / 2;
    setState(() => _down = true);
    _move(position, size);
  }

  void _move(Offset position, Size size) {
    if (!mounted || !_down || !widget.enabled) return;
    final length =
        widget.vertical ? widget.thumbSize.height : widget.thumbSize.width;
    final travel = widget.travel ??
        ((widget.vertical ? size.height : size.width) - length);
    if (travel <= 0) return;
    final value =
        (((widget.vertical ? position.dy : position.dx) - _grab) / travel)
            .clamp(0.0, 1.0);
    setState(() => _preview = value);
    if (!widget.commitOnRelease) widget.onChanged(value);
  }

  void _end({bool canceled = false}) {
    if (!mounted) return;
    final commit =
        _down && !canceled && widget.enabled && widget.commitOnRelease
            ? _preview
            : null;
    setState(() {
      _down = false;
      _pointer = null;
      _preview = null;
    });
    if (commit != null) widget.onChanged(commit);
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final size = constraints.biggest;
        final value = (_preview ?? widget.value).clamp(0.0, 1.0);
        void step(double delta) {
          if (widget.enabled) widget.onChanged((value + delta).clamp(0.0, 1.0));
        }

        return Tooltip(
            message:
                '${widget.label}: ${widget.formatValue?.call(value) ?? widget.semanticValue ?? '${(value * 100).round()}%'}',
            child: Semantics(
                label: widget.label,
                value: widget.formatValue?.call(value) ??
                    widget.semanticValue ??
                    '${(value * 100).round()}%',
                increasedValue: widget.formatValue != null
                    ? widget.formatValue!((value + .04).clamp(0.0, 1.0))
                    : widget.semanticValue != null
                        ? '${(12 - (value + (widget.vertical ? -.04 : .04)).clamp(0.0, 1.0) * 24).toStringAsFixed(1)} dB'
                        : '${((value + .04).clamp(0.0, 1.0) * 100).round()}%',
                decreasedValue: widget.formatValue != null
                    ? widget.formatValue!((value - .04).clamp(0.0, 1.0))
                    : widget.semanticValue != null
                        ? '${(12 - (value + (widget.vertical ? .04 : -.04)).clamp(0.0, 1.0) * 24).toStringAsFixed(1)} dB'
                        : '${((value - .04).clamp(0.0, 1.0) * 100).round()}%',
                slider: true,
                enabled: widget.enabled,
                onIncrease: widget.enabled
                    ? () => step(widget.vertical ? -.04 : .04)
                    : null,
                onDecrease: widget.enabled
                    ? () => step(widget.vertical ? 0.04 : -0.04)
                    : null,
                child: Focus(
                  focusNode: _focusNode,
                  onKeyEvent: (node, event) {
                    if (event is! KeyDownEvent || !widget.enabled) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
                        event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      step(widget.vertical ? -.04 : .04);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                        event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      step(widget.vertical ? 0.04 : -0.04);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: GestureDetector(
                      onDoubleTap: widget.enabled ? widget.onDoubleTap : null,
                      child: Listener(
                          onPointerDown: (e) {
                            if (_pointer != null || !widget.enabled) return;
                            _pointer = e.pointer;
                            _focusNode.requestFocus();
                            _start(e.localPosition, size);
                          },
                          onPointerMove: (e) {
                            if (e.pointer == _pointer) {
                              _move(e.localPosition, size);
                            }
                          },
                          onPointerUp: (e) {
                            if (e.pointer == _pointer) _end();
                          },
                          onPointerCancel: (e) {
                            if (e.pointer == _pointer) _end(canceled: true);
                          },
                          child: CustomPaint(
                              painter: _SliderPainter(widget, value, _down)))),
                )));
      });
}

class _SliderPainter extends CustomPainter {
  const _SliderPainter(this.slider, this.value, this.pressed);
  final _PixelSlider slider;
  final double value;
  final bool pressed;
  @override
  void paint(Canvas canvas, Size size) {
    final image = slider.image;
    final background = slider.background;
    if (image != null && background != null) {
      paintSprite(canvas, image, background, Offset.zero & size);
    } else if (image == null) {
      final start = slider.vertical
          ? Offset(size.width / 2, slider.thumbSize.height / 2)
          : Offset(slider.thumbSize.width / 2, size.height / 2);
      final end = slider.vertical
          ? Offset(size.width / 2, size.height - slider.thumbSize.height / 2)
          : Offset(size.width - slider.thumbSize.width / 2, size.height / 2);
      final track = Paint()
        ..color = CrossAmpTheme.line
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(start, end, track);
      if (slider.enabled) {
        track.color = _green;
        canvas.drawLine(slider.vertical ? end : start,
            Offset.lerp(start, end, value)!, track);
      }
    }
    final travel = slider.travel ??
        ((slider.vertical ? size.height : size.width) -
            (slider.vertical
                ? slider.thumbSize.height
                : slider.thumbSize.width));
    final target = Rect.fromLTWH(
        slider.vertical
            ? ((size.width - slider.thumbSize.width) / 2).floorToDouble()
            : (value * travel).floorToDouble(),
        slider.vertical
            ? (value * travel).floorToDouble()
            : ((size.height - slider.thumbSize.height) / 2).floorToDouble(),
        slider.thumbSize.width,
        slider.thumbSize.height);
    final thumb = pressed ? (slider.activeThumb ?? slider.thumb) : slider.thumb;
    if (image != null && thumb != null) {
      paintSprite(canvas, image, thumb, target);
    } else {
      final handle = Rect.fromCenter(
          center: target.center,
          width: slider.vertical ? 9 : 5,
          height: slider.vertical ? 4 : 8);
      canvas.drawRRect(
          RRect.fromRectAndRadius(handle, const Radius.circular(2)),
          Paint()..color = slider.enabled ? _green : CrossAmpTheme.muted);
    }
  }

  @override
  bool shouldRepaint(_SliderPainter old) => true;
}

class _Marquee extends StatefulWidget {
  const _Marquee({required this.image, required this.text});
  final ui.Image? image;
  final String text;
  @override
  State<_Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<_Marquee>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation =
      AnimationController(vsync: this, duration: const Duration(seconds: 12));
  @override
  void didUpdateWidget(_Marquee old) {
    super.didUpdateWidget(old);
    if (widget.text != old.text) {
      _animation.value = 0;
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final double width;
        if (widget.image == null) {
          final text = _labelPainter(widget.text, _green, 7);
          width = text.width;
          text.dispose();
        } else {
          width = widget.text.length * 5.0;
        }
        if (width > constraints.maxWidth && !_animation.isAnimating) {
          _animation.repeat();
        } else if (width <= constraints.maxWidth && _animation.isAnimating) {
          _animation.stop();
        }
        return Semantics(
            label: widget.text,
            child: ClipRect(
                child: AnimatedBuilder(
                    animation: _animation,
                    builder: (context, child) {
                      final offset = width > constraints.maxWidth
                          ? (_animation.value * (width + 25)).floorToDouble()
                          : 0.0;
                      return CustomPaint(
                          painter: _PixelTextPainter(widget.image, widget.text,
                              offset, width > constraints.maxWidth));
                    })));
      });
}

class _TextPixels extends StatelessWidget {
  const _TextPixels({required this.image, required this.text});
  final ui.Image? image;
  final String text;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _PixelTextPainter(image, text, 0, false));
}

class _PixelTextPainter extends CustomPainter {
  const _PixelTextPainter(this.image, this.text, this.offset, this.repeat);
  final ui.Image? image;
  final String text;
  final double offset;
  final bool repeat;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (image == null) {
      final painter = _labelPainter(text, _green, 7);
      painter.paint(canvas, Offset(-offset, 0));
      if (repeat) {
        painter.paint(canvas, Offset(painter.width + 25 - offset, 0));
      }
      painter.dispose();
      canvas.restore();
      return;
    }
    final value = repeat ? '$text     $text' : text;
    final s = image!;
    // TEXT.BMP uses fixed 5x6 glyphs, 31 columns, never proportional text.
    const punctuation = '0123456789….:()-\'!_+\\/[]^&%,=\$#';
    for (var i = 0; i < value.length; i++) {
      final c = value[i].toLowerCase();
      var col = 30;
      var row = 0;
      final code = c.codeUnitAt(0);
      if (code >= 97 && code <= 122) {
        col = code - 97;
      } else if (c == '"') {
        col = 26;
      } else if (c == '@') {
        col = 27;
      } else if (punctuation.contains(c)) {
        row = 1;
        col = punctuation.indexOf(c);
      } else if (c == '?') {
        row = 2;
        col = 3;
      } else if (c == '*') {
        row = 2;
        col = 4;
      }
      final x = i * 5.0 - offset;
      if (x + 5 >= 0 && x < size.width) {
        paintSprite(canvas, s, _r(col * 5.0, row * 6.0, 5, 6), _r(x, 0, 5, 6));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PixelTextPainter old) =>
      old.image != image ||
      old.text != text ||
      old.offset != offset ||
      old.repeat != repeat;
}

TextPainter _labelPainter(
        String text, Color color, double fontSize) =>
    TextPainter(
        text: TextSpan(
            text: text,
            style: _small.copyWith(fontSize: fontSize, color: color)),
        textDirection: TextDirection.ltr)
      ..layout();

void _label(Canvas canvas, String text, Offset offset,
    {Color color = _silver, double fontSize = 8}) {
  final painter = _labelPainter(text, color, fontSize);
  painter.paint(canvas, offset);
  painter.dispose();
}

void _frame(Canvas canvas, Rect rect) {
  canvas.drawRect(rect, Paint()..color = _panel);
  canvas.drawRect(
      rect.deflate(.5),
      Paint()
        ..color = CrossAmpTheme.line
        ..style = PaintingStyle.stroke);
}

void _fallbackTitle(Canvas canvas, double width, String title) {
  canvas.drawRect(
      _r(1, 1, width - 2, 13), Paint()..color = CrossAmpTheme.surface);
  canvas.drawLine(const Offset(18, 13.5), Offset(width - 34, 13.5),
      Paint()..color = CrossAmpTheme.line);
  final caption = TextPainter(
      text: TextSpan(
          text: title,
          style: _small.copyWith(
              fontSize: 7,
              fontWeight: FontWeight.w600,
              letterSpacing: .6,
              color: CrossAmpTheme.text)),
      textDirection: TextDirection.ltr)
    ..layout(maxWidth: width - 72);
  caption.paint(canvas, Offset((width - caption.width) / 2, 3));
  caption.dispose();
}

class _ButtonPainter extends CustomPainter {
  const _ButtonPainter(this.pressed, this.selected,
      {this.primary = false, this.hover = false, this.enabled = true});
  final bool pressed, selected, primary, hover, enabled;
  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(1), const Radius.circular(2.5));
    final fill = primary && enabled
        ? CrossAmpTheme.accent
        : selected || pressed || hover
            ? CrossAmpTheme.selected
            : CrossAmpTheme.surface;
    canvas.drawRRect(r, Paint()..color = fill);
    canvas.drawRRect(
        r,
        Paint()
          ..color = selected || (hover && enabled)
              ? CrossAmpTheme.accent
              : CrossAmpTheme.line
          ..strokeWidth = .65
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_ButtonPainter old) =>
      old.pressed != pressed ||
      old.selected != selected ||
      old.primary != primary ||
      old.hover != hover ||
      old.enabled != enabled;
}
