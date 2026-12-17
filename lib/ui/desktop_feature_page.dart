// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../services/player_session.dart';
import '../services/remote_collection_file_editor.dart';
import 'about_page.dart';
import 'device_link_page.dart';
import 'feature_chrome.dart';
import 'media_library_page.dart';
import 'queue_tools_page.dart';
import 'radio_center.dart';
import 'system_controls_page.dart';

/// A full existing feature page is the native component's root. Its navigator
/// belongs to that child, so dialogs and detail pages never cover the player.
class DesktopFeaturePage extends StatefulWidget {
  const DesktopFeaturePage({super.key, required this.session});
  final PlayerSession session;
  @override
  State<DesktopFeaturePage> createState() => _DesktopFeaturePageState();
}

class _DesktopFeaturePageState extends State<DesktopFeaturePage> {
  late Future<void> _ready = _initialize();
  PlayerSession get s => widget.session;

  Future<void> _initialize() async {
    switch (s.kind) {
      case 'mediaLibrary':
        await s.ensureMediaLibrary();
      case 'radioCenter':
        await s.ensureRadioLibrary();
      case 'systemControls':
        await s.initializeSystemFeature();
      case 'deviceLink':
        await s.deviceLinkFeature.refresh();
    }
  }

  Widget _page() => switch (s.kind) {
        'about' => const CrossAmpAboutPage(android: false),
        'queueTools' => QueueToolsPage(session: s),
        'systemControls' => SystemControlsPage(session: s),
        'deviceLink' => DeviceLinkPage(feature: s.deviceLinkFeature),
        'radioCenter' => RadioCenterPage(
            library: s.radioLibrary!,
            session: s,
            onAdd: (station, mode) async {
              final result = await s.featureRequest('radioCenter', 'add',
                  {'station': station.toJson(), 'addMode': mode.name});
              if (result['error'] != null) {
                throw StateError(result['error'] as String);
              }
            }),
        'mediaLibrary' => MediaLibraryPage(
            library: s.mediaLibrary!,
            fileEditor: RemoteCollectionFileEditor(
                (op, args) => s.featureRequest('mediaLibrary', op, args)),
            onAddSource: () async {
              await s.featureRequest('mediaLibrary', 'pickSource');
            },
            onQueue: (ids, mode) async {
              await s.featureRequest(
                  'mediaLibrary', 'queue', {'ids': ids, 'addMode': mode.name});
            }),
        _ => throw StateError('Unsupported feature component ${s.kind}'),
      };

  @override
  Widget build(BuildContext context) => CrossAmpFeatureScope(
      skin: s.skin,
      scale: s.scale,
      onDrag: windowManager.startDragging,
      onClose: s.close,
      onResizeStart: (p) => s.beginAuxiliaryResize(p),
      onResizeUpdate: (p) => s.updateAuxiliaryResize(p),
      onResizeEnd: s.endAuxiliaryResize,
      child: FutureBuilder<void>(
          future: _ready,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return CrossAmpPage(
                  title: s.kind,
                  body: Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('Could not open this component: ${snapshot.error}'),
                    TextButton(
                        onPressed: () => setState(() {
                              _ready = _initialize();
                            }),
                        child: const Text('Retry')),
                  ])));
            }
            if (snapshot.connectionState != ConnectionState.done) {
              return CrossAmpPage(
                  title: s.kind,
                  body: const Center(child: CircularProgressIndicator()));
            }
            return _page();
          }));
}
