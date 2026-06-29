import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../src/rust/api/skin.dart';

/// Converts a [BitmapDto] (raw RGBA bytes from Rust) into a Flutter [ui.Image].
Future<ui.Image> bitmapDtoToUiImage(BitmapDto dto) async {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    dto.rgba,
    dto.width,
    dto.height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// Holds all decoded [ui.Image] objects for a loaded skin.
class SkinImageCache {
  final ui.Image mainBmp;
  final ui.Image cbuttons;
  final ui.Image titleBar;
  final ui.Image posBar;
  final ui.Image numbers;
  final ui.Image playPaus;
  final ui.Image shufRep;
  final ui.Image volume;
  final ui.Image balance;
  final ui.Image eqMain;
  final ui.Image pledit;
  final ui.Image monoster;
  final ui.Image text;

  const SkinImageCache({
    required this.mainBmp,
    required this.cbuttons,
    required this.titleBar,
    required this.posBar,
    required this.numbers,
    required this.playPaus,
    required this.shufRep,
    required this.volume,
    required this.balance,
    required this.eqMain,
    required this.pledit,
    required this.monoster,
    required this.text,
  });

  /// Build a [SkinImageCache] from a [SkinDataDto] returned by the Rust bridge.
  static Future<SkinImageCache> fromDto(SkinDataDto dto) async {
    final images = await Future.wait([
      bitmapDtoToUiImage(dto.mainBmp),
      bitmapDtoToUiImage(dto.cbuttons),
      bitmapDtoToUiImage(dto.titleBar),
      bitmapDtoToUiImage(dto.posBar),
      bitmapDtoToUiImage(dto.numbers),
      bitmapDtoToUiImage(dto.playPaus),
      bitmapDtoToUiImage(dto.shufRep),
      bitmapDtoToUiImage(dto.volume),
      bitmapDtoToUiImage(dto.balance),
      bitmapDtoToUiImage(dto.eqMain),
      bitmapDtoToUiImage(dto.pledit),
      bitmapDtoToUiImage(dto.monoster),
      bitmapDtoToUiImage(dto.text),
    ]);
    return SkinImageCache(
      mainBmp:  images[0],
      cbuttons: images[1],
      titleBar: images[2],
      posBar:   images[3],
      numbers:  images[4],
      playPaus: images[5],
      shufRep:  images[6],
      volume:   images[7],
      balance:  images[8],
      eqMain:   images[9],
      pledit:   images[10],
      monoster: images[11],
      text:     images[12],
    );
  }

  void dispose() {
    mainBmp.dispose();
    cbuttons.dispose();
    titleBar.dispose();
    posBar.dispose();
    numbers.dispose();
    playPaus.dispose();
    shufRep.dispose();
    volume.dispose();
    balance.dispose();
    eqMain.dispose();
    pledit.dispose();
    monoster.dispose();
    text.dispose();
  }
}

/// Service that loads .wsz skins via the Rust bridge and produces a
/// [SkinImageCache] ready for rendering.
class SkinService {
  SkinService._();
  static final instance = SkinService._();

  SkinImageCache? _cache;
  SkinImageCache? get current => _cache;

  /// Load a skin from an absolute file [path].
  /// Disposes the previous skin cache if one is loaded.
  Future<SkinImageCache> loadFromFile(String path) async {
    final dto = loadSkinFromFile(path: path);
    final cache = await SkinImageCache.fromDto(dto);
    _cache?.dispose();
    _cache = cache;
    return cache;
  }

  /// Load a skin from raw [bytes] (e.g. a bundled default skin).
  Future<SkinImageCache> loadFromBytes(Uint8List bytes) async {
    final dto = loadSkinFromBytes(data: bytes);
    final cache = await SkinImageCache.fromDto(dto);
    _cache?.dispose();
    _cache = cache;
    return cache;
  }
}

/// [InheritedWidget] that makes the current [SkinImageCache] available to the
/// entire widget tree.
///
/// Usage:
/// ```dart
/// final skin = SkinProvider.of(context);
/// canvas.drawImage(skin.mainBmp, Offset.zero, Paint());
/// ```
class SkinProvider extends InheritedWidget {
  const SkinProvider({
    super.key,
    required this.skin,
    required super.child,
  });

  final SkinImageCache skin;

  static SkinImageCache of(BuildContext context) {
    final provider =
        context.dependOnInheritedWidgetOfExactType<SkinProvider>();
    assert(provider != null, 'No SkinProvider found in widget tree');
    return provider!.skin;
  }

  @override
  bool updateShouldNotify(SkinProvider oldWidget) => skin != oldWidget.skin;
}
