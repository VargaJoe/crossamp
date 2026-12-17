// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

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

  /// Classic 24-entry palette: background, dots, spectrum, scope, peak.
  final List<Color> visualizerColors;
  final Color playlistNormal;
  final Color playlistCurrent;
  final Color playlistBackground;
  final Color playlistSelectedBackground;

  static const defaultVisualizerColors = <Color>[
    Color(0xff000000),
    Color(0xff182129),
    Color(0xffef3110),
    Color(0xffce2910),
    Color(0xffd65a00),
    Color(0xffd66600),
    Color(0xffd67300),
    Color(0xffc67b08),
    Color(0xffdea518),
    Color(0xffd6b521),
    Color(0xffbdde29),
    Color(0xff94de21),
    Color(0xff29ce10),
    Color(0xff32be10),
    Color(0xff39b510),
    Color(0xff319c08),
    Color(0xff299400),
    Color(0xff188408),
    Color(0xffffffff),
    Color(0xffd6d6de),
    Color(0xffb5bdbd),
    Color(0xffa0aaaf),
    Color(0xff949ca5),
    Color(0xff969696),
  ];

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
    this.visualizerColors = defaultVisualizerColors,
    this.playlistNormal = const Color(0xff00ff00),
    this.playlistCurrent = const Color(0xffffffff),
    this.playlistBackground = const Color(0xff000000),
    this.playlistSelectedBackground = const Color(0xff0000c6),
  });

  /// Build a [SkinImageCache] from a [SkinDataDto] returned by the Rust bridge.
  static Future<SkinImageCache> fromDto(SkinDataDto dto) async {
    final images = <ui.Image>[];
    final bitmaps = <BitmapDto>[
      dto.mainBmp,
      dto.cbuttons,
      dto.titleBar,
      dto.posBar,
      dto.numbers,
      dto.playPaus,
      dto.shufRep,
      dto.volume,
      dto.balance,
      dto.eqMain,
      dto.pledit,
      dto.monoster,
      dto.text,
    ];
    try {
      for (final bitmap in bitmaps) {
        images.add(await bitmapDtoToUiImage(bitmap));
      }
    } catch (_) {
      for (final image in images) {
        image.dispose();
      }
      rethrow;
    }
    return SkinImageCache(
      mainBmp: images[0],
      cbuttons: images[1],
      titleBar: images[2],
      posBar: images[3],
      numbers: images[4],
      playPaus: images[5],
      shufRep: images[6],
      volume: images[7],
      balance: images[8],
      eqMain: images[9],
      pledit: images[10],
      monoster: images[11],
      text: images[12],
      visualizerColors: List<Color>.unmodifiable(
        dto.visualizerColors.map((color) => Color(color)),
      ),
      playlistNormal: Color(dto.playlistNormal),
      playlistCurrent: Color(dto.playlistCurrent),
      playlistBackground: Color(dto.playlistBackground),
      playlistSelectedBackground: Color(dto.playlistSelectedBackground),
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

  int _generation = 0;

  Future<SkinImageCache> loadFromFile(String path) =>
      _load(() => loadSkinFromFile(path: path));

  Future<SkinImageCache> loadFromBytes(Uint8List bytes) =>
      _load(() => loadSkinFromBytes(data: bytes));

  Future<SkinImageCache> _load(Future<SkinDataDto> Function() decode) async {
    final generation = ++_generation;
    final cache = await SkinImageCache.fromDto(await decode());
    if (generation != _generation) {
      cache.dispose();
      throw StateError('Skin load superseded');
    }
    final previous = _cache;
    _cache = cache;
    // Keep the old image alive until widgets have painted the replacement.
    WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    WidgetsBinding.instance.scheduleFrame();
    return cache;
  }

  void clear() {
    _generation++;
    final previous = _cache;
    _cache = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    WidgetsBinding.instance.scheduleFrame();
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
    final provider = context.dependOnInheritedWidgetOfExactType<SkinProvider>();
    assert(provider != null, 'No SkinProvider found in widget tree');
    return provider!.skin;
  }

  @override
  bool updateShouldNotify(SkinProvider oldWidget) => skin != oldWidget.skin;
}
