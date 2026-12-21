// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../services/visualization_service.dart';

class VisualizationDialog extends StatelessWidget {
  const VisualizationDialog({super.key, required this.service});
  final VisualizationService service;
  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      service.showError(e);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final values = service.choices;
        final current = service.current;
        return AlertDialog(
            title: const Text('Visualizations'),
            content: SizedBox(
                width: 500,
                child: SingleChildScrollView(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      Text(service.opened
                          ? 'The visualization window is open.'
                          : 'The visualization window is closed.'),
                      const SizedBox(height: 8),
                      DropdownButton<String>(
                          isExpanded: true,
                          value: values.any((v) => v.id == service.selected)
                              ? service.selected
                              : null,
                          hint: const Text('Select a preset'),
                          items: [
                            for (final preset in values)
                              DropdownMenuItem(
                                  value: preset.id,
                                  child: Text(preset.title,
                                      overflow: TextOverflow.ellipsis))
                          ],
                          onChanged: (id) {
                            if (id != null) run(() => service.select(id));
                          }),
                      Wrap(spacing: 4, runSpacing: 4, children: [
                        TextButton(
                            onPressed: service.opened
                                ? () => run(() => service.command(2, a: -1))
                                : null,
                            child: const Text('Fullscreen')),
                        TextButton(
                            onPressed: () => run(() => service.next(true)),
                            child: const Text('Previous')),
                        TextButton(
                            onPressed: () => run(() => service.next()),
                            child: const Text('Next')),
                        TextButton(
                            onPressed: () => run(service.randomPreset),
                            child: const Text('Random')),
                        TextButton(
                            onPressed: current == null
                                ? null
                                : () => run(service.favorite),
                            child: Text(
                                service.favorites.contains(service.selected)
                                    ? '★ Favorite'
                                    : '☆ Favorite')),
                      ]),
                      CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Lock preset'),
                          value: service.locked,
                          onChanged: (v) =>
                              run(() => service.settings(pin: v))),
                      CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Shuffle presets automatically'),
                          value: service.random,
                          onChanged: (v) =>
                              run(() => service.settings(shuffle: v))),
                      CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Favorites only'),
                          value: service.favoritesOnly,
                          onChanged: (v) =>
                              run(() => service.settings(onlyFavorites: v))),
                      Row(children: [
                        const Text('Interval: '),
                        DropdownButton<int>(
                            value: service.interval,
                            items: [
                              for (final seconds in [10, 30, 60, 120, 300])
                                DropdownMenuItem(
                                    value: seconds, child: Text('$seconds s'))
                            ],
                            onChanged: (v) =>
                                run(() => service.settings(seconds: v))),
                        const Spacer(),
                        const Text('FPS: '),
                        DropdownButton<int>(
                            value: service.fps,
                            items: [
                              for (final fps in [15, 30, 60])
                                DropdownMenuItem(
                                    value: fps, child: Text('$fps'))
                            ],
                            onChanged: (v) =>
                                run(() => service.settings(frameRate: v)))
                      ]),
                      Wrap(spacing: 8, children: [
                        TextButton(
                            onPressed: () => run(() async {
                                  final result = await FilePicker.platform
                                      .pickFiles(
                                          type: FileType.custom,
                                          allowedExtensions: ['milk'],
                                          allowMultiple: true);
                                  if (result != null) {
                                    await service.importFiles(result.paths
                                        .whereType<String>()
                                        .toList());
                                  }
                                }),
                            child: const Text('Add .milk files…')),
                        TextButton(
                            onPressed: () => run(() async {
                                  final directory = await FilePicker.platform
                                      .getDirectoryPath();
                                  if (directory != null) {
                                    await service.importFolder(directory);
                                  }
                                }),
                            child: const Text('Add preset folder…')),
                      ]),
                      if (service.error != null)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: SelectableText(service.error!,
                                style: const TextStyle(
                                    color: Colors.orangeAccent))),
                      const Text(
                          'Importing copies presets and their textures. N/P: next/previous · R: random · L: lock · S: favorite · F/F11: fullscreen · Escape: back',
                          style: TextStyle(fontSize: 12)),
                      if (service.state['gpu'] is String &&
                          service.state['gpu'] != '')
                        Text(service.state['gpu'] as String,
                            style: const TextStyle(fontSize: 11)),
                    ]))),
            actions: [
              TextButton(
                  onPressed: () => run(service.close),
                  child: const Text('Close window')),
              TextButton(
                  onPressed: () => run(service.open),
                  child: const Text('Open window')),
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done')),
            ]);
      });
}
