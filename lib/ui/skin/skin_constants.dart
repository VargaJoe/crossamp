import 'dart:ui';

class WinampCoords {
  WinampCoords._();

  static const Size mainWindowSize = Size(275, 116);

  static const Rect titleBarRect = Rect.fromLTWH(0, 0, 275, 14);
  static const Rect timeDisplayRect = Rect.fromLTWH(26, 26, 65, 13);
  static const Rect titleMarqueeRect = Rect.fromLTWH(111, 27, 153, 10);
  static const Rect spectrumRect = Rect.fromLTWH(24, 43, 75, 16);

  static const double clutterButtonsY = 22;
  static const double clutterButtonWidth = 7;
  static const double clutterButtonHeight = 9;
  static const double clutterButtonsGap = 1;
  static const double clutterButtonsStartX = 136;
}
