// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/material.dart';

import '../../services/skin_service.dart';
import '../crossamp_theme.dart';

/// The playlist is the resize-corner reference for every classic component.
/// Imported skins already paint their own corner from PLEDIT; never overlay it.
class ClassicResizeIndicator extends StatelessWidget {
  const ClassicResizeIndicator({super.key, this.skin, this.scale = 1});

  final SkinImageCache? skin;
  final double scale;

  @override
  Widget build(BuildContext context) => skin != null
      ? const SizedBox.expand()
      : Align(
          alignment: Alignment.bottomRight,
          child: Icon(Icons.south_east,
              size: 13 * scale, color: CrossAmpTheme.muted));
}
