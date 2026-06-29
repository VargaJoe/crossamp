import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/skin/skin_constants.dart';

class MainWindowPage extends StatefulWidget {
  const MainWindowPage({super.key});

  @override
  State<MainWindowPage> createState() => _MainWindowPageState();
}

class _MainWindowPageState extends State<MainWindowPage> {
  SkinImageCache? _skin;
  String _status = 'Press O to load a .wsz skin';
  Duration _position = Duration.zero;
  Timer? _clockTimer;
  Timer? _marqueeTimer;
  double _marqueeOffset = 0;

  static const String _trackTitle = 'CrossAmp - Ready';

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        return;
      }
      setState(() => _position += const Duration(seconds: 1));
    });
    _marqueeTimer = Timer.periodic(const Duration(milliseconds: 70), (_) {
      if (!mounted) {
        return;
      }
      setState(() => _marqueeOffset += 1.2);
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _marqueeTimer?.cancel();
    super.dispose();
  }

  Future<void> _pickAndLoadSkin() async {
    setState(() => _status = 'Picking .wsz...');

    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['wsz'],
      dialogTitle: 'Select a .wsz Winamp skin',
    );

    if (picked == null || picked.files.single.path == null) {
      setState(() => _status = 'No file selected.');
      return;
    }

    final path = picked.files.single.path!;
    setState(() => _status = 'Loading $path');

    try {
      final cache = await SkinService.instance.loadFromFile(path);
      if (!mounted) {
        return;
      }
      setState(() {
        _skin = cache;
        _status = 'Loaded skin: ${cache.mainBmp.width}x${cache.mainBmp.height}';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _status = 'Failed to load skin: $error');
    }
  }

  void _onClutterButtonTap(String key) {
    if (key == 'O') {
      _pickAndLoadSkin();
      return;
    }

    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 900),
        content: Text('$key button not wired yet'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final minutes = _position.inMinutes.remainder(100).toString().padLeft(2, '0');
    final seconds = _position.inSeconds.remainder(60).toString().padLeft(2, '0');
    final clockText = '$minutes:$seconds';

    return SizedBox(
      width: WinampCoords.mainWindowSize.width,
      height: WinampCoords.mainWindowSize.height,
      child: Stack(
        children: [
          _SkinBackground(skin: _skin, status: _status),
          _ControlButtonsPreview(skin: _skin),
          _TitleBar(skinLoaded: _skin != null),
          _TimeDisplay(skin: _skin, text: clockText),
          _TrackTitleMarquee(
            skinLoaded: _skin != null,
            text: _trackTitle,
            offset: _marqueeOffset,
          ),
          _SpectrumPlaceholder(skinLoaded: _skin != null),
          _ClutterButtons(onTap: _onClutterButtonTap),
        ],
      ),
    );
  }
}

class _SkinBackground extends StatelessWidget {
  const _SkinBackground({
    required this.skin,
    required this.status,
  });

  final SkinImageCache? skin;
  final String status;

  @override
  Widget build(BuildContext context) {
    if (skin == null) {
      return Container(
        width: WinampCoords.mainWindowSize.width,
        height: WinampCoords.mainWindowSize.height,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1D2230), Color(0xFF0A0B10)],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(
              status,
              style: const TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFFE6E6E6),
                fontSize: 8,
              ),
            ),
          ),
        ),
      );
    }

    return RawImage(
      image: skin!.mainBmp,
      width: WinampCoords.mainWindowSize.width,
      height: WinampCoords.mainWindowSize.height,
      fit: BoxFit.none,
      filterQuality: FilterQuality.none,
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar({required this.skinLoaded});

  final bool skinLoaded;

  @override
  Widget build(BuildContext context) {
    return Positioned.fromRect(
      rect: WinampCoords.titleBarRect,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => windowManager.startDragging(),
        child: Stack(
          children: [
            if (!skinLoaded)
              const Positioned(
                left: 8,
                top: 2,
                child: Text(
                  'CrossAmp',
                  style: TextStyle(
                    color: Color(0xFFCCCED4),
                    fontSize: 8,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Positioned(
              left: 264,
              top: 3,
              width: 9,
              height: 9,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: windowManager.close,
                child: Container(
                  color: skinLoaded ? Colors.transparent : const Color(0xFF7B2026),
                  alignment: Alignment.center,
                  child: Text(
                    'x',
                    style: TextStyle(
                      color: skinLoaded ? Colors.transparent : Colors.white,
                      fontSize: 7,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimeDisplay extends StatelessWidget {
  const _TimeDisplay({
    required this.skin,
    required this.text,
  });

  final SkinImageCache? skin;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Positioned.fromRect(
      rect: WinampCoords.timeDisplayRect,
      child: CustomPaint(
        painter: _SpriteTimePainter(skin: skin, text: text),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _SpriteTimePainter extends CustomPainter {
  _SpriteTimePainter({required this.skin, required this.text});

  final SkinImageCache? skin;
  final String text;

  @override
  void paint(Canvas canvas, Size size) {
    if (skin == null) {
      final backdrop = Paint()..color = const Color(0xFF16181F);
      canvas.drawRect(Offset.zero & size, backdrop);
      _paintFallbackText(canvas, size, text);
      return;
    }

    final numbers = skin!.numbers;
    final glyphCount = 11;
    final glyphWidth = numbers.width / glyphCount;
    final glyphHeight = numbers.height.toDouble();

    final totalWidth = text.length * glyphWidth;
    var x = math.max(0.0, (size.width - totalWidth) / 2);
    final y = math.max(0.0, (size.height - glyphHeight) / 2);

    for (final char in text.split('')) {
      final index = _glyphIndex(char);
      final src = Rect.fromLTWH(index * glyphWidth, 0, glyphWidth, glyphHeight);
      final dst = Rect.fromLTWH(x, y, glyphWidth, glyphHeight);
      canvas.drawImageRect(numbers, src, dst, Paint()..filterQuality = FilterQuality.none);
      x += glyphWidth;
    }
  }

  int _glyphIndex(String char) {
    if (char == ':') {
      return 10;
    }

    final digit = int.tryParse(char);
    return digit == null ? 0 : digit.clamp(0, 9);
  }

  void _paintFallbackText(Canvas canvas, Size size, String value) {
    final paragraphStyle = ui.ParagraphStyle(fontSize: size.height * 0.8);
    final builder = ui.ParagraphBuilder(paragraphStyle)
      ..pushStyle(
        ui.TextStyle(
          color: const Color(0xFFE0EDFF),
          fontFamily: 'monospace',
        ),
      )
      ..addText(value);

    final paragraph = builder.build()
      ..layout(ui.ParagraphConstraints(width: size.width));
    final dx = (size.width - paragraph.maxIntrinsicWidth) / 2;
    final dy = (size.height - paragraph.height) / 2;
    canvas.drawParagraph(paragraph, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(covariant _SpriteTimePainter oldDelegate) {
    return oldDelegate.skin != skin || oldDelegate.text != text;
  }
}

class _TrackTitleMarquee extends StatelessWidget {
  const _TrackTitleMarquee({
    required this.skinLoaded,
    required this.text,
    required this.offset,
  });

  final bool skinLoaded;
  final String text;
  final double offset;

  @override
  Widget build(BuildContext context) {
    return Positioned.fromRect(
      rect: WinampCoords.titleMarqueeRect,
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final contentWidth = text.length * 6.7;
            final loop = math.max(width + contentWidth + 16, 1);
            final x = width - (offset % loop);

            final textStyle = TextStyle(
              color: skinLoaded ? const Color(0xFF00FF00) : const Color(0xFF9AC6FF),
              fontSize: 7,
              fontWeight: FontWeight.w500,
            );

            return Stack(
              children: [
                Positioned(
                  left: x,
                  top: 0,
                  child: Text(text, style: textStyle, maxLines: 1),
                ),
                Positioned(
                  left: x + contentWidth + 16,
                  top: 0,
                  child: Text(text, style: textStyle, maxLines: 1),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SpectrumPlaceholder extends StatelessWidget {
  const _SpectrumPlaceholder({required this.skinLoaded});

  final bool skinLoaded;

  @override
  Widget build(BuildContext context) {
    return Positioned.fromRect(
      rect: WinampCoords.spectrumRect,
      child: Container(
        decoration: BoxDecoration(
          color: skinLoaded ? Colors.transparent : const Color(0xFF2C2F37),
          border: skinLoaded
              ? null
              : Border.all(color: const Color(0xFF4A4F5C), width: 1.0),
        ),
      ),
    );
  }
}

class _ClutterButtons extends StatelessWidget {
  const _ClutterButtons({required this.onTap});

  final void Function(String key) onTap;

  @override
  Widget build(BuildContext context) {
    const labels = ['O', 'A', 'I', 'D', 'V'];

    return Positioned(
      left: WinampCoords.clutterButtonsStartX,
      top: WinampCoords.clutterButtonsY,
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Padding(
              padding: EdgeInsets.only(
                right: i == labels.length - 1
                    ? 0
                    : WinampCoords.clutterButtonsGap,
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(labels[i]),
                child: Container(
                  width: WinampCoords.clutterButtonWidth,
                  height: WinampCoords.clutterButtonHeight,
                  alignment: Alignment.center,
                  color: Colors.transparent,
                  child: Text(
                    labels[i],
                    style: const TextStyle(
                      color: Color(0xFFDDE4F0),
                      fontSize: 6,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ControlButtonsPreview extends StatelessWidget {
  const _ControlButtonsPreview({required this.skin});

  final SkinImageCache? skin;

  @override
  Widget build(BuildContext context) {
    if (skin == null) {
      return const SizedBox.shrink();
    }

    final strip = skin!.cbuttons;
    final frameHeight = strip.height / 3;

    return Positioned(
      left: 16,
      top: 88,
      width: strip.width.toDouble(),
      height: frameHeight,
      child: CustomPaint(
        painter: _SpriteSlicePainter(
          image: strip,
          source: Rect.fromLTWH(0, 0, strip.width.toDouble(), frameHeight),
        ),
      ),
    );
  }
}

class _SpriteSlicePainter extends CustomPainter {
  _SpriteSlicePainter({required this.image, required this.source});

  final ui.Image image;
  final Rect source;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      source,
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  @override
  bool shouldRepaint(covariant _SpriteSlicePainter oldDelegate) {
    return oldDelegate.image != image || oldDelegate.source != source;
  }
}
