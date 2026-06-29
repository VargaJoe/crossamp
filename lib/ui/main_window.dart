import 'dart:async';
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
  Duration _position = Duration.zero;
  Timer? _positionTimer;

  @override
  void initState() {
    super.initState();
    _positionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _position += const Duration(seconds: 1));
    });
  }

  @override
  void dispose() {
    _positionTimer?.cancel();
    super.dispose();
  }

  Future<void> _pickAndLoadSkin() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['wsz'],
      dialogTitle: 'Select a .wsz Winamp skin',
    );
    if (picked == null || picked.files.single.path == null) return;
    try {
      final cache =
          await SkinService.instance.loadFromFile(picked.files.single.path!);
      if (!mounted) return;
      setState(() => _skin = cache);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final mm =
        _position.inMinutes.remainder(100).toString().padLeft(2, '0');
    final ss =
        _position.inSeconds.remainder(60).toString().padLeft(2, '0');
    final clockText = '$mm:$ss';
    final skin = _skin;

    return ColoredBox(
      color: Colors.black,
      child: SizedBox(
        width: WinampCoords.mainWindowSize.width,
        height: WinampCoords.mainWindowSize.height,
        child: Stack(
          children: [
            // ── Background ──────────────────────────────────────────────────
            // Skin loaded: full main.bmp stretched to fit the logical window.
            // No skin: minimal dark placeholder.
            if (skin != null)
              RawImage(
                image: skin.mainBmp,
                width: WinampCoords.mainWindowSize.width,
                height: WinampCoords.mainWindowSize.height,
                // BoxFit.fill is critical: ui.Image is in physical pixels;
                // without fill the image would be smaller than the logical
                // window on high-DPI screens and all hit regions would shift.
                fit: BoxFit.fill,
                filterQuality: FilterQuality.none,
              )
            else
              _NoSkinFallback(onOpenSkin: _pickAndLoadSkin),

            // ── Time display (skin number sprites, no backdrop) ──────────────
            if (skin != null)
              Positioned.fromRect(
                rect: WinampCoords.timeDisplayRect,
                child: CustomPaint(
                  painter: _TimeDigitPainter(
                    numbers: skin.numbers,
                    text: clockText,
                  ),
                ),
              ),

            // ── Drag-to-move: entire title bar region ────────────────────────
            Positioned.fromRect(
              rect: WinampCoords.titleBarRect,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => windowManager.startDragging(),
                child: const SizedBox.expand(),
              ),
            ),

            // ── Close button hit area ────────────────────────────────────────
            Positioned(
              left: WinampCoords.closeButtonX,
              top: WinampCoords.closeButtonY,
              width: WinampCoords.closeButtonSize,
              height: WinampCoords.closeButtonSize,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: windowManager.close,
                child: const SizedBox.expand(),
              ),
            ),

            // ── O clutter button hit area (open skin picker) ─────────────────
            Positioned(
              left: WinampCoords.clutterButtonsStartX,
              top: WinampCoords.clutterButtonsY,
              width: WinampCoords.clutterButtonWidth,
              height: WinampCoords.clutterButtonHeight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _pickAndLoadSkin,
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Fallback UI before any skin is loaded ──────────────────────────────────

class _NoSkinFallback extends StatelessWidget {
  const _NoSkinFallback({required this.onOpenSkin});

  final VoidCallback onOpenSkin;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: WinampCoords.mainWindowSize.width,
      height: WinampCoords.mainWindowSize.height,
      child: ColoredBox(
        color: const Color(0xFF1B1F2E),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => windowManager.startDragging(),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text(
                'CrossAmp',
                style: TextStyle(
                  color: Color(0xFF88AADD),
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              GestureDetector(
                onTap: onOpenSkin,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A3050),
                    border: Border.all(color: const Color(0xFF4466AA)),
                  ),
                  child: const Text(
                    'OPEN SKIN (.wsz)',
                    style: TextStyle(color: Color(0xFF88AADD), fontSize: 7),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Time digit sprite painter ──────────────────────────────────────────────
// Renders MM:SS using nums_ex.bmp sprite glyphs.
// No background fill — skin's main.bmp shows through.

class _TimeDigitPainter extends CustomPainter {
  const _TimeDigitPainter({required this.numbers, required this.text});

  final ui.Image numbers;
  final String text;

  @override
  void paint(Canvas canvas, Size size) {
    // Winamp nums_ex.bmp layout: 11 equal-width glyphs (0-9 then colon)
    const glyphCount = 11;
    final glyphW = numbers.width / glyphCount;
    final glyphH = numbers.height.toDouble();

    final chars = text.split('');
    final totalW = chars.length * glyphW;
    var x = (size.width - totalW) / 2;
    final y = (size.height - glyphH) / 2;
    final paint = Paint()..filterQuality = FilterQuality.none;

    for (final char in chars) {
      final idx =
          char == ':' ? 10 : (int.tryParse(char) ?? 0).clamp(0, 9);
      canvas.drawImageRect(
        numbers,
        Rect.fromLTWH(idx * glyphW, 0, glyphW, glyphH),
        Rect.fromLTWH(x, y, glyphW, glyphH),
        paint,
      );
      x += glyphW;
    }
  }

  @override
  bool shouldRepaint(covariant _TimeDigitPainter old) =>
      old.text != text || old.numbers != numbers;
}
