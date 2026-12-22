// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';

import '../services/skin_service.dart';
import 'crossamp_theme.dart';

typedef AuxiliaryCommand = Future<void> Function(
    String op, Map<String, dynamic> args);

String _bounded(Object? value, [int limit = 2000]) {
  final text = value?.toString() ?? '';
  return text.length <= limit ? text : '${text.substring(0, limit)}…';
}

Widget _contentTheme(BuildContext context, SkinImageCache? skin, Widget child) {
  final palette = CrossAmpPalette.forSkin(skin);
  final theme = CrossAmpTheme.forSkin(skin);
  return Theme(
    data: theme,
    child: Material(
      color: palette.background,
      child: DefaultTextStyle(
        style: TextStyle(color: palette.text, fontSize: 12, height: 1.3),
        child: child,
      ),
    ),
  );
}

/// Snapshot-driven controls; the main window owns services and file choosers.
class VisualizationSettingsContent extends StatefulWidget {
  const VisualizationSettingsContent({
    super.key,
    required this.snapshot,
    required this.onCommand,
    this.skin,
    this.mobile = false,
  });
  final Map<String, dynamic> snapshot;
  final AuxiliaryCommand onCommand;
  final SkinImageCache? skin;
  final bool mobile;

  @override
  State<VisualizationSettingsContent> createState() =>
      _VisualizationSettingsContentState();
}

class _VisualizationSettingsContentState
    extends State<VisualizationSettingsContent> {
  int _pending = 0;
  bool _closing = false, _pickingImport = false;
  String? _error;
  String _search = '';
  final _searchController = TextEditingController();
  String? _removeCandidate;
  String? _packageSelection;
  (String?, String, int)? _bulkRemoveCandidate;

  List<(String, String, int)> _packages(Map<String, dynamic> data) {
    final seen = <String>{};
    return [
      for (final item in (data['importPackages'] is List
              ? data['importPackages'] as List
              : [])
          .take(512))
        if (item is Map &&
            item['id'] is String &&
            (item['id'] as String).isNotEmpty &&
            item['count'] is int &&
            (item['count'] as int) > 0 &&
            seen.add(item['id'] as String))
          (
            item['id'] as String,
            _bounded(item['label'], 512),
            item['count'] as int
          ),
    ];
  }

  bool _sameImportScope(
      Map<String, dynamic> before, Map<String, dynamic> after) {
    if (before['importedCount'] != after['importedCount']) return false;
    final previous = _packages(before);
    final current = _packages(after);
    if (previous.length != current.length) return false;
    for (var i = 0; i < previous.length; i++) {
      if (previous[i] != current[i]) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant VisualizationSettingsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.snapshot['selected'] != oldWidget.snapshot['selected'] ||
        widget.snapshot['selectedImported'] != true) {
      _removeCandidate = null;
    }
    if (!_sameImportScope(oldWidget.snapshot, widget.snapshot)) {
      _bulkRemoveCandidate = null;
    }
    if (!_packages(widget.snapshot)
        .any((package) => package.$1 == _packageSelection)) {
      _packageSelection = null;
    }
  }

  Future<void> _run(String op, [Map<String, dynamic> args = const {}]) async {
    setState(() {
      _pending++;
      if (op == 'close') _closing = true;
      if (op == 'importFiles' || op == 'importFolder') {
        _pickingImport = true;
        _search = '';
        _searchController.clear();
      }
      _error = null;
    });
    try {
      await widget.onCommand(op, args);
    } catch (error) {
      if (mounted) setState(() => _error = _bounded(error));
    } finally {
      if (mounted) {
        setState(() {
          _pending--;
          if (op == 'close') _closing = false;
          if (op == 'importFiles' || op == 'importFolder') {
            _pickingImport = false;
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.snapshot;
    final theme = Theme.of(context);
    final palette = CrossAmpPalette.forSkin(widget.skin);
    final foreground = palette.text;
    final bodyStyle = widget.mobile
        ? theme.textTheme.titleMedium!
            .copyWith(color: theme.colorScheme.onSurface)
        : TextStyle(color: foreground, fontSize: 12, height: 1.3);
    final secondaryStyle = widget.mobile
        ? theme.textTheme.bodyMedium!
            .copyWith(color: theme.colorScheme.onSurfaceVariant)
        : const TextStyle(fontSize: 11);
    final multilineStyle =
        widget.mobile ? secondaryStyle : secondaryStyle.copyWith(height: 1.4);
    final dropdownStyle = widget.mobile
        ? bodyStyle
        : TextStyle(color: foreground, fontSize: 12, height: 1.2);
    final selected =
        data['selected'] is String ? data['selected'] as String : '';
    final seen = <String>{};
    final choices = <(String, String, String)>[];
    for (final item
        in (data['choices'] is List ? data['choices'] as List : []).take(512)) {
      if (item is Map && item['id'] is String) {
        final id = item['id'] as String;
        if (id.isNotEmpty && seen.add(id)) {
          final title = _bounded(item['title'], 256);
          final label = _bounded(item['label'] ?? item['title'], 512);
          choices.add((id, label.isEmpty ? id : label, title));
        }
      }
    }
    final query = _search.trim().toLowerCase();
    final filtered = choices
        .where((choice) =>
            query.isEmpty ||
            choice.$2.toLowerCase().contains(query) ||
            choice.$3.toLowerCase().contains(query))
        .toList(growable: false);
    final selectedChoices = choices.where((choice) => choice.$1 == selected);
    final selectedLabel =
        selectedChoices.isEmpty ? selected : selectedChoices.first.$2;
    final selectedVisible = filtered.any((choice) => choice.$1 == selected);
    final removable =
        data['selectedImported'] == true && selectedChoices.isNotEmpty;
    final packages = _packages(data);
    final packageId =
        _packageSelection ?? (packages.isEmpty ? null : packages.first.$1);
    final selectedPackages =
        packages.where((package) => package.$1 == packageId);
    final selectedPackage =
        selectedPackages.isEmpty ? null : selectedPackages.first;
    final importedCount =
        data['importedCount'] is int ? data['importedCount'] as int : 0;
    final favorite = data['favorites'] is Iterable &&
        (data['favorites'] as Iterable).take(512).contains(selected);
    final opened = data['opened'] == true;
    final busy = _pending > 0 || data['importing'] == true;
    final error = _error ?? _bounded(data['error']);
    final fps = [15, 30, 60].contains(data['fps']) ? data['fps'] as int : 30;
    final interval = [10, 30, 60, 120, 300].contains(data['interval'])
        ? data['interval'] as int
        : 30;
    Widget button(String label, String op,
        {bool enabled = true, Map<String, dynamic> args = const {}}) {
      return TextButton(
          onPressed: enabled ? () => unawaited(_run(op, args)) : null,
          child: Text(label));
    }

    Widget check(String label, String field, String argument) {
      final checked = data[field] == true;
      return Semantics(
        label: label,
        checked: checked,
        child: InkWell(
          onTap: busy
              ? null
              : () => unawaited(_run('settings', {argument: !checked})),
          child: Row(children: [
            Checkbox(
                value: checked,
                onChanged: busy
                    ? null
                    : (value) =>
                        unawaited(_run('settings', {argument: value}))),
            Expanded(child: Text(label)),
          ]),
        ),
      );
    }

    Widget timingSetting(
        String label, String key, int value, List<int> options, String argument,
        {String suffix = ''}) {
      final dropdown = DropdownButton<int>(
        key: ValueKey(key),
        value: value,
        isExpanded: widget.mobile,
        isDense: !widget.mobile,
        itemHeight: widget.mobile ? null : kMinInteractiveDimension,
        style: widget.mobile
            ? bodyStyle
            : TextStyle(color: foreground, fontSize: 12),
        items: [
          for (final option in options)
            DropdownMenuItem(value: option, child: Text('$option$suffix')),
        ],
        onChanged: busy
            ? null
            : (value) => unawaited(_run('settings', {argument: value})),
      );
      if (widget.mobile) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [Text(label), dropdown],
        );
      }
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label),
        const SizedBox(width: 4),
        dropdown,
      ]);
    }

    String presetCount(int count) => count == 1 ? '1 preset' : '$count presets';

    final timingSettings = [
      timingSetting('Interval:', 'visualization-interval', interval,
          [10, 30, 60, 120, 300], 'seconds',
          suffix: ' s'),
      timingSetting(
          'FPS:', 'visualization-fps', fps, [15, 30, 60], 'frameRate'),
    ];

    final content = SingleChildScrollView(
      padding: EdgeInsets.all(widget.mobile ? 16 : 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(spacing: 8, runSpacing: 2, children: [
            Text(opened ? 'Window open' : 'Window closed',
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: widget.mobile
                        ? (opened
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface)
                        : opened
                            ? palette.accent
                            : palette.text)),
            Text(query.isEmpty
                ? presetCount(choices.length)
                : '${filtered.length} / ${presetCount(choices.length)}'),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 4, runSpacing: 4, children: [
            button('Add .milk files…', 'importFiles', enabled: !busy),
            button('Add preset folder…', 'importFolder', enabled: !busy),
            if (data['importing'] == true && data['canCancelImport'] == true)
              button('Cancel import', 'cancelImport'),
          ]),
          if (_pickingImport || data['importing'] == true) ...[
            const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  _bounded(data['importProgress']).isNotEmpty
                      ? _bounded(data['importProgress'])
                      : 'Selecting files or importing presets…',
                  key: const ValueKey('visualization-import-progress'),
                  style: secondaryStyle),
            ),
          ],
          if (_bounded(data['importSummary']).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SelectableText(_bounded(data['importSummary']),
                  key: const ValueKey('visualization-import-summary'),
                  style: multilineStyle),
            ),
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  'The 512-preset limit includes built-in presets. '
                  'For large packs, select a smaller subfolder or individual .milk files.',
                  style: secondaryStyle)),
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey('visualization-preset-search'),
            controller: _searchController,
            enabled: !busy,
            style: widget.mobile
                ? bodyStyle
                : TextStyle(color: foreground, fontSize: 12),
            decoration: widget.mobile
                ? InputDecoration(
                    hintText: 'Search presets…',
                    hintStyle: secondaryStyle,
                    border: const OutlineInputBorder(),
                  )
                : const InputDecoration(
                    hintText: 'Search presets…',
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.zero),
                  ),
            onChanged: (value) => setState(() => _search = value),
          ),
          const SizedBox(height: 6),
          DropdownButton<String>(
            key: const ValueKey('visualization-preset-choice'),
            isExpanded: true,
            isDense: !widget.mobile,
            itemHeight: widget.mobile ? null : kMinInteractiveDimension,
            value: selectedVisible ? selected : null,
            hint: Text('Select a preset',
                style: widget.mobile
                    ? secondaryStyle
                    : const TextStyle(fontSize: 12)),
            style: dropdownStyle,
            items: [
              for (final choice in filtered)
                DropdownMenuItem(
                    value: choice.$1,
                    child: Text(choice.$2,
                        maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: busy || filtered.isEmpty
                ? null
                : (id) {
                    if (id != null) unawaited(_run('select', {'id': id}));
                  },
          ),
          if (query.isNotEmpty && filtered.isEmpty)
            Text('No matches. Try a different search.',
                key: const ValueKey('visualization-search-empty'),
                style: secondaryStyle),
          if (selected.isNotEmpty && !selectedVisible)
            Text('Active preset: $selectedLabel',
                key: const ValueKey('visualization-hidden-selection'),
                style: secondaryStyle),
          const SizedBox(height: 8),
          Wrap(spacing: 4, runSpacing: 4, children: [
            button('Previous', 'next',
                enabled: !busy && choices.isNotEmpty,
                args: const {'previous': true}),
            button('Next', 'next',
                enabled: !busy && choices.isNotEmpty,
                args: const {'previous': false}),
            button('Random', 'random', enabled: !busy && choices.isNotEmpty),
            button(favorite ? '★ Favorite' : '☆ Favorite', 'favorite',
                enabled: !busy && selected.isNotEmpty),
          ]),
          const SizedBox(height: 8),
          check('Lock preset', 'locked', 'pin'),
          check('Shuffle presets automatically', 'random', 'shuffle'),
          check('Favorites only', 'favoritesOnly', 'onlyFavorites'),
          if (widget.mobile)
            Column(children: timingSettings)
          else
            Wrap(spacing: 20, runSpacing: 4, children: timingSettings),
          if (removable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _removeCandidate == selected
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Remove this preset from the library?\n'
                            '$selectedLabel\n'
                            'The original file will stay unchanged.'),
                        const SizedBox(height: 4),
                        Wrap(spacing: 4, runSpacing: 4, children: [
                          TextButton(
                            key: const ValueKey('visualization-remove-confirm'),
                            onPressed: busy
                                ? null
                                : () {
                                    final id = _removeCandidate!;
                                    setState(() => _removeCandidate = null);
                                    unawaited(_run('removeImport', {'id': id}));
                                  },
                            child: const Text('Confirm removal'),
                          ),
                          TextButton(
                            key: const ValueKey('visualization-remove-cancel'),
                            onPressed: busy
                                ? null
                                : () => setState(() => _removeCandidate = null),
                            child: const Text('Cancel'),
                          ),
                        ]),
                      ],
                    )
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: const ValueKey('visualization-remove-import'),
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  _bulkRemoveCandidate = null;
                                  _removeCandidate = selected;
                                }),
                        child: const Text('Remove imported preset…'),
                      ),
                    ),
            ),
          if (packages.isNotEmpty || importedCount > 0) ...[
            const SizedBox(height: 8),
            const Text('Imported pack:'),
            DropdownButton<String>(
              key: const ValueKey('visualization-import-package-choice'),
              isExpanded: true,
              isDense: !widget.mobile,
              itemHeight: widget.mobile ? null : kMinInteractiveDimension,
              value: packageId,
              hint: Text('Select an imported pack',
                  style: widget.mobile ? secondaryStyle : null),
              style: dropdownStyle,
              items: [
                for (final package in packages)
                  DropdownMenuItem(
                      value: package.$1,
                      child: Text('${package.$2} · ${presetCount(package.$3)}',
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: busy || packages.isEmpty
                  ? null
                  : (id) => setState(() {
                        _packageSelection = id;
                        _bulkRemoveCandidate = null;
                      }),
            ),
            Wrap(spacing: 4, runSpacing: 4, children: [
              TextButton(
                key: const ValueKey('visualization-remove-package'),
                onPressed: busy || selectedPackage == null
                    ? null
                    : () => setState(() {
                          _removeCandidate = null;
                          _bulkRemoveCandidate = selectedPackage;
                        }),
                child: const Text('Remove imported pack…'),
              ),
              TextButton(
                key: const ValueKey('visualization-remove-all-imports'),
                onPressed: busy || importedCount <= 0
                    ? null
                    : () => setState(() {
                          _removeCandidate = null;
                          _bulkRemoveCandidate =
                              (null, 'All imported presets', importedCount);
                        }),
                child: const Text('Remove all imported presets…'),
              ),
            ]),
            if (_bulkRemoveCandidate case final candidate?) ...[
              const SizedBox(height: 4),
              Text(
                  '${candidate.$1 == null ? 'Remove all imported presets?' : 'Remove this imported pack?'}\n'
                  '${candidate.$2}\n'
                  'Presets to remove from the library: ${candidate.$3}\n'
                  'Built-in presets and original files will stay unchanged.',
                  key: const ValueKey('visualization-bulk-remove-summary')),
              const SizedBox(height: 4),
              Wrap(spacing: 4, runSpacing: 4, children: [
                TextButton(
                  key: const ValueKey('visualization-bulk-remove-confirm'),
                  onPressed: busy
                      ? null
                      : () {
                          setState(() => _bulkRemoveCandidate = null);
                          unawaited(_run(
                              candidate.$1 == null
                                  ? 'removeAllImports'
                                  : 'removePackage',
                              {
                                if (candidate.$1 != null) 'id': candidate.$1,
                                'expectedCount': candidate.$3,
                              }));
                        },
                  child: const Text('Confirm removal'),
                ),
                TextButton(
                  key: const ValueKey('visualization-bulk-remove-cancel'),
                  onPressed: busy
                      ? null
                      : () => setState(() => _bulkRemoveCandidate = null),
                  child: const Text('Cancel'),
                ),
              ]),
            ],
          ],
          const SizedBox(height: 10),
          Wrap(spacing: 4, runSpacing: 4, children: [
            button('Open', 'open', enabled: !opened && !busy),
            button('Close', 'close', enabled: (opened || busy) && !_closing),
            button('Fullscreen', 'fullscreen', enabled: opened && !busy),
          ]),
          if (busy)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Working…', style: secondaryStyle)),
          if (error.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SelectableText(error,
                    style: widget.mobile
                        ? bodyStyle.copyWith(color: theme.colorScheme.error)
                        : const TextStyle(
                            fontSize: 12, color: Colors.orangeAccent))),
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                  'Click the visualization window to use shortcuts.\n'
                  'N/→: next · P/←: previous · R: random · L: lock\n'
                  'S: favorite · F/F11: fullscreen · Escape: back\n'
                  'In the search box, letters and arrow keys edit the text.',
                  style: multilineStyle)),
          if (_bounded(data['gpu']).isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SelectableText(_bounded(data['gpu'], 512),
                    style: secondaryStyle)),
        ],
      ),
    );
    if (!widget.mobile) return _contentTheme(context, widget.skin, content);
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: (theme.textButtonTheme.style ?? const ButtonStyle()).merge(
            TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              tapTargetSize: MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
            ),
          ),
        ),
        checkboxTheme: theme.checkboxTheme.copyWith(
          materialTapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
      ),
      child: Material(
        color: theme.scaffoldBackgroundColor,
        child: DefaultTextStyle(style: bodyStyle, child: content),
      ),
    );
  }
}

/// Selectable log text with bounded rows and bounded per-entry messages.
class SystemLogsContent extends StatefulWidget {
  const SystemLogsContent({
    super.key,
    required this.entries,
    this.onClear,
    this.onCopy,
    this.skin,
  });
  final List<Map<String, dynamic>> entries;
  final Future<void> Function()? onClear;
  final Future<void> Function(String text)? onCopy;
  final SkinImageCache? skin;

  @override
  State<SystemLogsContent> createState() => _SystemLogsContentState();
}

class _SystemLogsContentState extends State<SystemLogsContent> {
  bool _busy = false;
  String? _error;
  final _scroll = ScrollController();
  List<Map<String, dynamic>>? _pausedEntries;
  bool _tailScheduled = false;
  bool _jumpingToTail = false;
  bool _following = true;

  List<Map<String, dynamic>> _boundedEntries(
          List<Map<String, dynamic>> entries) =>
      entries
          .skip(entries.length > 1000 ? entries.length - 1000 : 0)
          .toList(growable: false);

  @override
  void initState() {
    super.initState();
    _scheduleTail();
  }

  @override
  void didUpdateWidget(covariant SystemLogsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entries.isEmpty) {
      _following = true;
      _pausedEntries = null;
    }
    if (_following) _scheduleTail();
  }

  void _scheduleTail() {
    if (_tailScheduled) return;
    _tailScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tailScheduled = false;
      if (mounted && _following && _scroll.hasClients) {
        _jumpingToTail = true;
        try {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        } finally {
          _jumpingToTail = false;
        }
      }
    });
  }

  void _follow(bool value) {
    if (_following == value) return;
    setState(() {
      _following = value;
      _pausedEntries = value
          ? null
          : _boundedEntries(widget.entries)
              .map(Map<String, dynamic>.of)
              .toList(growable: false);
    });
    if (value) _scheduleTail();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || _jumpingToTail) return false;
    if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _follow(notification.direction != ScrollDirection.forward &&
          notification.metrics.extentAfter <= 2);
    } else if (notification is ScrollUpdateNotification) {
      _follow(notification.metrics.extentAfter <= 2);
    } else if (notification is ScrollEndNotification &&
        !_following &&
        notification.metrics.extentAfter <= 2) {
      _follow(true);
    }
    return false;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = _bounded(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = _boundedEntries(_pausedEntries ?? widget.entries);
    final text = entries.map((entry) {
      return '${_bounded(entry['time'], 40)} '
          '[${_bounded(entry['level'], 16).toUpperCase()}] '
          '${_bounded(entry['source'], 80)}: ${_bounded(entry['message'])}';
    }).join('\n');
    return _contentTheme(
      context,
      widget.skin,
      Padding(
        padding: const EdgeInsets.all(8),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Entries: ${entries.length}'),
                TextButton(
                    key: const ValueKey('system-log-follow'),
                    onPressed: () => _follow(!_following),
                    child: Text(_following ? 'Pause' : 'Resume')),
                TextButton(
                    onPressed: _busy || entries.isEmpty
                        ? null
                        : () => unawaited(_run(() async {
                              if (widget.onCopy != null) {
                                await widget.onCopy!(text);
                              } else {
                                await Clipboard.setData(
                                    ClipboardData(text: text));
                              }
                            })),
                    child: const Text('Copy')),
                TextButton(
                    onPressed:
                        _busy || widget.onClear == null || entries.isEmpty
                            ? null
                            : () => unawaited(_run(widget.onClear!)),
                    child: const Text('Clear')),
              ]),
          if (_error != null)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_error!,
                    style: const TextStyle(color: Colors.orangeAccent))),
          const SizedBox(height: 6),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: CrossAmpPalette.forSkin(widget.skin).background,
                border: Border.all(
                    color: CrossAmpPalette.forSkin(widget.skin).line),
              ),
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: SingleChildScrollView(
                  key: const ValueKey('system-log-scroll'),
                  controller: _scroll,
                  padding: const EdgeInsets.all(6),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SelectableText(
                      entries.isEmpty ? 'No log entries.' : text,
                      style: TextStyle(
                          color: CrossAmpPalette.forSkin(widget.skin).text,
                          fontFamily: 'monospace',
                          fontSize: 12,
                          height: 1.4),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
