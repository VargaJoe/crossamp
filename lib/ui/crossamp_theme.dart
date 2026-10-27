import 'package:flutter/material.dart';

/// The same palette as website/styles.css and assets/branding/brand-guide.md.
abstract final class CrossAmpTheme {
  static const background = Color(0xff10151a);
  static const surface = Color(0xff192128);
  static const surfaceSoft = Color(0xff151c22);
  static const line = Color(0xff34424b);
  static const text = Color(0xffe7efe4);
  static const muted = Color(0xffadbdba);
  static const accent = Color(0xffa7ef74);
  static const selected = Color(0xff293d30);

  static ThemeData get material => ThemeData(
        brightness: Brightness.dark,
        useMaterial3: false,
        fontFamily: 'Segoe UI',
      ).copyWith(
        scaffoldBackgroundColor: background,
        canvasColor: surface,
        cardColor: surface,
        dialogTheme: const DialogThemeData(backgroundColor: surface),
        colorScheme: const ColorScheme.dark(
          primary: accent,
          onPrimary: background,
          secondary: accent,
          onSecondary: background,
          surface: surface,
          onSurface: text,
        ),
        dividerColor: line,
      );
}
