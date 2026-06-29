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
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final scaledWidth = WinampCoords.mainWindowSize.width * dpr;
    final scaledHeight = WinampCoords.mainWindowSize.height * dpr;

    final minutes = _position.inMinutes.remainder(100).toString().padLeft(2, '0');
    final seconds = _position.inSeconds.remainder(60).toString().padLeft(2, '0');
    final clockText = '$minutes:$seconds';

    return Scaffold(
      backgroundColor: const Color(0xFF060606),
      body: Center(
        child: SizedBox(
          width: WinampCoords.mainWindowSize.width,
          height: WinampCoords.mainWindowSize.height,
          child: ClipRect(
            child: Transform.scale(
              alignment: Alignment.topLeft,
              scale: 1 / dpr,
              child: SizedBox(
                width: scaledWidth,
                height: scaledHeight,
                child: Stack(
                  children: [
                    _SkinBackground(skin: _skin, dpr: dpr, status: _status),
                    _TitleBar(dpr: dpr),
                    _TimeDisplay(skin: _skin, dpr: dpr, text: clockText),
                    _TrackTitleMarquee(
                      dpr: dpr,
                      text: _trackTitle,
                      offset: _marqueeOffset,
                    ),
                    _SpectrumPlaceholder(dpr: dpr),
                    _ClutterButtons(
                      dpr: dpr,
                      onTap: _onClutterButtonTap,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkinBackground extends StatelessWidget {
  const _SkinBackground({
    required this.skin,
    required this.dpr,
    required this.status,
  });

  final SkinImageCache? skin;
  final double dpr;
  final String status;

  @override
  Widget build(BuildContext context) {
    if (skin == null) {
      return Container(
        width: WinampCoords.mainWindowSize.width * dpr,
        height: WinampCoords.mainWindowSize.height * dpr,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1D2230), Color(0xFF0A0B10)],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.all(8 * dpr),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(
              status,
              style: TextStyle(
                fontFamily: 'monospace',
                color: const Color(0xFFE6E6E6),
                fontSize: 8 * dpr,
              ),
            ),
          ),
        ),
      );
    }

    return RawImage(
      image: skin!.mainBmp,
      width: WinampCoords.mainWindowSize.width * dpr,
      height: WinampCoords.mainWindowSize.height * dpr,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.none,
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar({required this.dpr});

  final double dpr;

  @override
  Widget build(BuildContext context) {
    final titleRect = _scaleRect(WinampCoords.titleBarRect, dpr);

    return Positioned.fromRect(
      rect: titleRect,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => windowManager.startDragging(),
        child: Stack(
          children: [
            Positioned(
              left: 8 * dpr,
              top: 2 * dpr,
              child: Text(
                'CrossAmp',
                style: TextStyle(
                  color: const Color(0xFFCCCED4),
                  fontSize: 8 * dpr,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Positioned(
              left: 264 * dpr,
              top: 3 * dpr,
              width: 9 * dpr,
              height: 9 * dpr,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: windowManager.close,
                child: Container(
                  color: const Color(0xFF7B2026),
                  alignment: Alignment.center,
                  child: Text(
                    'x',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 7 * dpr,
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
    required this.dpr,
    required this.text,
  });

  final SkinImageCache? skin;
  final double dpr;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Positioned.fromRect(
      rect: _scaleRect(WinampCoords.timeDisplayRect, dpr),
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
    final backdrop = Paint()..color = const Color(0xFF16181F);
    canvas.drawRect(Offset.zero & size, backdrop);

    if (skin == null) {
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
    required this.dpr,
    required this.text,
    required this.offset,
  });

  final double dpr;
  final String text;
  final double offset;

  @override
  Widget build(BuildContext context) {
    final scaledRect = _scaleRect(WinampCoords.titleMarqueeRect, dpr);

    return Positioned.fromRect(
      rect: scaledRect,
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final contentWidth = text.length * (6.7 * dpr);
            final loop = math.max(width + contentWidth + (16 * dpr), 1);
            final x = width - (offset % loop);

            final textStyle = TextStyle(
              color: const Color(0xFF9AC6FF),
              fontSize: 8 * dpr,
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
                  left: x + contentWidth + (16 * dpr),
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
  const _SpectrumPlaceholder({required this.dpr});

  final double dpr;

  @override
  Widget build(BuildContext context) {
    return Positioned.fromRect(
      rect: _scaleRect(WinampCoords.spectrumRect, dpr),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF2C2F37),
          border: Border.all(color: const Color(0xFF4A4F5C), width: 1.0),
        ),
      ),
    );
  }
}

class _ClutterButtons extends StatelessWidget {
  const _ClutterButtons({
    required this.dpr,
    required this.onTap,
  });

  final double dpr;
  final void Function(String key) onTap;

  @override
  Widget build(BuildContext context) {
    const labels = ['O', 'A', 'I', 'D', 'V'];

    return Positioned(
      left: WinampCoords.clutterButtonsStartX * dpr,
      top: WinampCoords.clutterButtonsY * dpr,
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Padding(
              padding: EdgeInsets.only(
                right: i == labels.length - 1
                    ? 0
                    : WinampCoords.clutterButtonsGap * dpr,
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(labels[i]),
                child: Container(
                  width: WinampCoords.clutterButtonWidth * dpr,
                  height: WinampCoords.clutterButtonHeight * dpr,
                  alignment: Alignment.center,
                  color: const Color(0xFF2A2F37),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      color: const Color(0xFFD5D8E0),
                      fontSize: 6 * dpr,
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

Rect _scaleRect(Rect rect, double scale) {
  return Rect.fromLTWH(
    rect.left * scale,
    rect.top * scale,
    rect.width * scale,
    rect.height * scale,
  );
}
