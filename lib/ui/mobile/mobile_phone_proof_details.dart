// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/material.dart';
import '../../services/android_runtime.dart';

/// Opt-in viewport and renderer counters for physical-phone acceptance.
/// Never expose media locators or imported file paths in this readout.
class MobilePhoneProofDetails extends StatelessWidget {
  const MobilePhoneProofDetails(
      {super.key, required this.animation, required this.snapshot});

  final Listenable animation;
  final Map<String, dynamic> Function() snapshot;

  String _insets(EdgeInsets value) =>
      '${value.left}, ${value.top}, ${value.right}, ${value.bottom}';

  @override
  Widget build(BuildContext context) {
    // Capture the source MediaQuery before SafeArea removes its padding.
    final media = MediaQuery.of(context);
    return Scaffold(
        appBar: AppBar(
            automaticallyImplyLeading: false,
            title: const Text('Phone proof details')),
        body: SafeArea(
            child: AnimatedBuilder(
                animation: animation,
                builder: (context, _) {
                  final renderer = snapshot();
                  final state = renderer['state'] as Map? ?? const {};
                  final text = <String>[
                    'Size: ${media.size.width} × ${media.size.height} dp',
                    'Device pixel ratio: ${media.devicePixelRatio}',
                    'Text scale (14 dp): ${media.textScaler.scale(14) / 14}',
                    'Safe-area padding L/T/R/B: ${_insets(media.padding)} dp',
                    'System view padding L/T/R/B: ${_insets(media.viewPadding)} dp',
                    'View insets L/T/R/B: ${_insets(media.viewInsets)} dp',
                    'Orientation: ${media.orientation.name}',
                    'Visualization opened: ${renderer['opened'] == true}',
                    for (final key in const [
                      'frames',
                      'pcmFrames',
                      'pcmSerial',
                      'rms',
                      'fps',
                      'rate',
                      'frameHash',
                      'gpu',
                      'renderer',
                      'textureId',
                      'ready',
                      'running',
                      'visible',
                      'fullscreen',
                      'width',
                      'height',
                      'renderWidth',
                      'renderHeight',
                      'audioActive',
                    ])
                      '$key: ${state[key] ?? 'unavailable'}',
                    if (AndroidRuntime.assetReceipts.isNotEmpty)
                      'Imported original asset stream hashes (this run):',
                    for (final receipt in AndroidRuntime.assetReceipts)
                      '${receipt['name']} · ${receipt['bytes']} bytes\nSHA-256: ${receipt['sha256']}',
                  ].join('\n');
                  return SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: SelectableText(text));
                })));
  }
}
