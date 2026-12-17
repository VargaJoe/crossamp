// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:ui';

class WinampCoords {
  WinampCoords._();

  static const Size mainWindowSize = Size(275, 116);

  // Winamp 2.x pixel-accurate hit regions
  static const Rect titleBarRect = Rect.fromLTWH(0, 0, 275, 14);
  static const Rect timeDisplayRect = Rect.fromLTWH(26, 26, 65, 13);
  static const Rect titleMarqueeRect = Rect.fromLTWH(111, 27, 153, 10);
  static const Rect spectrumRect = Rect.fromLTWH(24, 43, 75, 16);

  // Close button (top-right corner of title bar)
  static const double closeButtonX = 264;
  static const double closeButtonY = 3;
  static const double closeButtonSize = 9;

  // Clutter bar: O/A/I/D/V small buttons
  static const double clutterButtonsY = 58;
  static const double clutterButtonWidth = 8;
  static const double clutterButtonHeight = 8;
  static const double clutterButtonsGap = 1;
  static const double clutterButtonsStartX = 164;
}
