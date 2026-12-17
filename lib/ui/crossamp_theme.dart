// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/material.dart';

import '../services/skin_service.dart';

/// Semantic colours shared by classic modules and readable feature pages.
@immutable
class CrossAmpPalette {
  const CrossAmpPalette(
      {required this.background,
      required this.surface,
      required this.surfaceSoft,
      required this.line,
      required this.text,
      required this.muted,
      required this.accent,
      required this.selected});

  factory CrossAmpPalette.forSkin(SkinImageCache? skin) {
    if (skin == null) return CrossAmpTheme.palette;
    final background = skin.playlistBackground;
    final foreground = skin.playlistNormal;
    return CrossAmpPalette(
      background: background,
      surface: Color.lerp(background, foreground, 0.09)!,
      surfaceSoft: Color.lerp(background, foreground, 0.04)!,
      line: Color.lerp(background, foreground, 0.35)!,
      text: foreground,
      muted: Color.lerp(background, foreground, 0.72)!,
      accent: skin.playlistCurrent,
      selected: skin.playlistSelectedBackground,
    );
  }

  final Color background, surface, surfaceSoft, line;
  final Color text, muted, accent, selected;
}

/// The same default palette as assets/branding/brand-guide.md.
abstract final class CrossAmpTheme {
  static const background = Color(0xff10151a);
  static const surface = Color(0xff192128);
  static const surfaceSoft = Color(0xff151c22);
  static const line = Color(0xff34424b);
  static const text = Color(0xffe7efe4);
  static const muted = Color(0xffadbdba);
  static const accent = Color(0xffa7ef74);
  static const selected = Color(0xff293d30);
  static const palette = CrossAmpPalette(
      background: background,
      surface: surface,
      surfaceSoft: surfaceSoft,
      line: line,
      text: text,
      muted: muted,
      accent: accent,
      selected: selected);

  // Playback-position rebuilds must reuse the skin's existing ThemeData.
  static final _defaultMobile = _build(palette, mobile: true);
  static final _defaultDesktop = _build(palette, mobile: false);
  static final _skinThemes = Expando<Map<bool, ThemeData>>();
  static ThemeData get material => _defaultMobile;

  static ThemeData forSkin(SkinImageCache? skin, {bool mobile = false}) {
    if (skin == null) return mobile ? _defaultMobile : _defaultDesktop;
    final cached = _skinThemes[skin] ??= <bool, ThemeData>{};
    return cached.putIfAbsent(
        mobile, () => _build(CrossAmpPalette.forSkin(skin), mobile: mobile));
  }

  static ThemeData _build(CrossAmpPalette p, {required bool mobile}) {
    final base = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: false,
      fontFamily: 'Segoe UI',
      visualDensity: mobile ? VisualDensity.standard : VisualDensity.compact,
      materialTapTargetSize: mobile
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
    );
    final textTheme = base.typography.englishLike
        .merge(base.textTheme)
        .apply(bodyColor: p.text, displayColor: p.text);
    final compactText = textTheme.copyWith(
      bodyLarge: textTheme.bodyLarge!.copyWith(fontSize: 13),
      bodyMedium: textTheme.bodyMedium!.copyWith(fontSize: 12),
      bodySmall: textTheme.bodySmall!.copyWith(fontSize: 11),
      titleMedium: textTheme.titleMedium!.copyWith(fontSize: 13),
      labelLarge: textTheme.labelLarge!.copyWith(fontSize: 12),
    );
    final shape = RoundedRectangleBorder(side: BorderSide(color: p.line));
    final buttons = ButtonStyle(
      shape: WidgetStatePropertyAll(shape),
      minimumSize:
          WidgetStatePropertyAll(Size(mobile ? 48 : 0, mobile ? 48 : 28)),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(
          horizontal: mobile ? 16 : 8, vertical: mobile ? 12 : 5)),
      foregroundColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.disabled)
              ? p.muted.withValues(alpha: 0.5)
              : p.text),
      backgroundColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.pressed) ||
                  states.contains(WidgetState.selected)
              ? p.selected
              : p.surface),
      overlayColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.focused)
              ? p.accent.withValues(alpha: 0.22)
              : p.accent.withValues(alpha: 0.1)),
      side: WidgetStateProperty.resolveWith((states) => BorderSide(
          color: states.contains(WidgetState.focused) ? p.accent : p.line)),
      // Button defaults resolve the current, localized labelLarge. Keeping this
      // inherited also lets accessibility/app typography overrides propagate.
    );
    return base.copyWith(
      textTheme: mobile ? textTheme : compactText,
      scaffoldBackgroundColor: p.background,
      canvasColor: p.surface,
      cardColor: p.surface,
      disabledColor: p.muted.withValues(alpha: 0.5),
      hintColor: p.muted,
      dividerColor: p.line,
      focusColor: p.accent.withValues(alpha: 0.22),
      hoverColor: p.accent.withValues(alpha: 0.1),
      highlightColor: p.selected,
      colorScheme: ColorScheme.dark(
          primary: p.accent,
          onPrimary: p.background,
          primaryContainer: p.selected,
          onPrimaryContainer: p.text,
          secondary: p.accent,
          onSecondary: p.background,
          secondaryContainer: p.selected,
          onSecondaryContainer: p.text,
          surface: p.surface,
          onSurface: p.text,
          onSurfaceVariant: p.muted),
      appBarTheme: AppBarTheme(
          backgroundColor: p.surface,
          foregroundColor: p.text,
          elevation: 0,
          shape: Border(bottom: BorderSide(color: p.line))),
      dialogTheme: DialogThemeData(
          backgroundColor: p.background,
          shape: shape,
          titleTextStyle: textTheme.titleMedium),
      textButtonTheme: TextButtonThemeData(style: buttons),
      outlinedButtonTheme: OutlinedButtonThemeData(style: buttons),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: buttons.copyWith(elevation: const WidgetStatePropertyAll(0))),
      filledButtonTheme: FilledButtonThemeData(
          style: buttons.copyWith(
              foregroundColor: WidgetStatePropertyAll(p.background),
              backgroundColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.disabled) ? p.line : p.accent))),
      iconButtonTheme: IconButtonThemeData(
          style: ButtonStyle(
              foregroundColor: WidgetStatePropertyAll(p.text),
              minimumSize:
                  WidgetStatePropertyAll(Size.square(mobile ? 48 : 28)),
              shape: WidgetStatePropertyAll(shape))),
      inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: p.surfaceSoft,
          isDense: !mobile,
          contentPadding:
              EdgeInsets.symmetric(horizontal: 10, vertical: mobile ? 14 : 8),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.line)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.line)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: p.accent, width: 2)),
          hintStyle: TextStyle(color: p.muted)),
      cardTheme: CardThemeData(
          color: p.surface,
          elevation: 0,
          shape: shape,
          margin: const EdgeInsets.symmetric(vertical: 4)),
      chipTheme: ChipThemeData(
          shape: const RoundedRectangleBorder(),
          side: BorderSide(color: p.line),
          backgroundColor: p.surface,
          selectedColor: p.selected,
          secondarySelectedColor: p.selected,
          disabledColor: p.line.withValues(alpha: 0.5),
          checkmarkColor: p.accent,
          labelStyle: (mobile ? textTheme : compactText).labelLarge,
          secondaryLabelStyle: (mobile ? textTheme : compactText)
              .labelLarge!
              .copyWith(color: p.accent),
          padding:
              EdgeInsets.symmetric(horizontal: 8, vertical: mobile ? 8 : 4),
          labelPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4)),
      listTileTheme: ListTileThemeData(
          textColor: p.text,
          iconColor: p.muted,
          selectedColor: p.accent,
          selectedTileColor: p.selected,
          dense: !mobile,
          minVerticalPadding: mobile ? 8 : 4,
          shape:
              Border(bottom: BorderSide(color: p.line.withValues(alpha: 0.5)))),
      popupMenuTheme: PopupMenuThemeData(
          color: p.surface,
          elevation: 2,
          shape: shape,
          textStyle: (mobile ? textTheme : compactText).bodyMedium),
      scrollbarTheme: ScrollbarThemeData(
          radius: Radius.zero,
          thumbColor: WidgetStatePropertyAll(p.muted),
          trackColor: WidgetStatePropertyAll(p.surfaceSoft)),
      checkboxTheme: CheckboxThemeData(
          side: BorderSide(color: p.muted),
          shape: const RoundedRectangleBorder(),
          materialTapTargetSize: mobile
              ? MaterialTapTargetSize.padded
              : MaterialTapTargetSize.shrinkWrap),
      toggleButtonsTheme: ToggleButtonsThemeData(
          borderRadius: BorderRadius.zero,
          borderColor: p.line,
          selectedBorderColor: p.accent,
          color: p.text,
          selectedColor: p.accent,
          fillColor: p.selected,
          constraints: BoxConstraints(
              minHeight: mobile ? 48 : 28, minWidth: mobile ? 48 : 28)),
      textSelectionTheme: TextSelectionThemeData(
          cursorColor: p.accent,
          selectionColor: p.selected,
          selectionHandleColor: p.accent),
      tabBarTheme: TabBarThemeData(
          labelColor: p.accent,
          unselectedLabelColor: p.muted,
          indicatorColor: p.accent),
    );
  }
}
