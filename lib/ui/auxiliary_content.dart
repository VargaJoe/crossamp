import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/skin_service.dart';

typedef AuxiliaryCommand = Future<void> Function(
    String op, Map<String, dynamic> args);

const _silver = Color(0xffb5b5bc);
const _surface = Color(0xff292938);
const _background = Color(0xff080b08);
const _accent = Color(0xff00e600);

String _bounded(Object? value, [int limit = 2000]) {
  final text = value?.toString() ?? '';
  return text.length <= limit ? text : '${text.substring(0, limit)}…';
}

Widget _contentTheme(BuildContext context, SkinImageCache? skin, Widget child) {
  final foreground = skin?.playlistCurrent ?? _silver;
  final accent = skin?.playlistNormal ?? _accent;
  final background = skin?.playlistBackground ?? _background;
  final theme = Theme.of(context).copyWith(
    brightness: Brightness.dark,
    colorScheme: ColorScheme.dark(
        primary: accent,
        onPrimary: background,
        surface: _surface,
        onSurface: foreground),
    canvasColor: _surface,
    disabledColor: foreground.withValues(alpha: 0.45),
    textTheme: Theme.of(context).textTheme.apply(
        bodyColor: foreground, displayColor: foreground),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: foreground,
        backgroundColor: _surface,
        minimumSize: const Size(0, 28),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 12, height: 1.2),
        side: BorderSide(color: foreground.withValues(alpha: 0.25)),
        shape: const RoundedRectangleBorder(),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: foreground),
    ),
  );
  return Theme(
    data: theme,
    child: Material(
      color: background,
      child: DefaultTextStyle(
        style: TextStyle(color: foreground, fontSize: 12, height: 1.3),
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
  });
  final Map<String, dynamic> snapshot;
  final AuxiliaryCommand onCommand;
  final SkinImageCache? skin;

  @override
  State<VisualizationSettingsContent> createState() =>
      _VisualizationSettingsContentState();
}

class _VisualizationSettingsContentState
    extends State<VisualizationSettingsContent> {
  int _pending = 0;
  bool _closing = false;
  String? _error;

  Future<void> _run(String op, [Map<String, dynamic> args = const {}]) async {
    setState(() {
      _pending++;
      if (op == 'close') _closing = true;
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
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.snapshot;
    final selected = data['selected'] is String ? data['selected'] as String : '';
    final seen = <String>{};
    final choices = <(String, String)>[];
    for (final item in (data['choices'] is List ? data['choices'] as List : [])
        .take(512)) {
      if (item is Map && item['id'] is String) {
        final id = item['id'] as String;
        if (id.isNotEmpty && seen.add(id)) {
          choices.add((id, _bounded(item['title'], 256)));
        }
      }
    }
    final favorite = data['favorites'] is Iterable &&
        (data['favorites'] as Iterable).take(512).contains(selected);
    final opened = data['opened'] == true;
    final busy = _pending > 0;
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

    return _contentTheme(
      context,
      widget.skin,
      SingleChildScrollView(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(spacing: 8, runSpacing: 2, children: [
              Text(opened ? 'Ablak nyitva' : 'Ablak zárva',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: opened
                          ? widget.skin?.playlistNormal ?? _accent
                          : widget.skin?.playlistCurrent ?? _silver)),
              Text('${choices.length} preset'),
            ]),
            const SizedBox(height: 6),
            DropdownButton<String>(
              key: const ValueKey('visualization-preset-choice'),
              isExpanded: true,
              isDense: true,
              value: choices.any((choice) => choice.$1 == selected)
                  ? selected
                  : null,
              hint: const Text('Preset kiválasztása',
                  style: TextStyle(fontSize: 12)),
              style: TextStyle(
                  color: widget.skin?.playlistCurrent ?? _silver,
                  fontSize: 12,
                  height: 1.2),
              items: [
                for (final choice in choices)
                  DropdownMenuItem(
                      value: choice.$1,
                      child: Text(choice.$2,
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: busy
                  ? null
                  : (id) {
                      if (id != null) unawaited(_run('select', {'id': id}));
                    },
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 4, runSpacing: 4, children: [
              button('Előző', 'next',
                  enabled: !busy && choices.isNotEmpty,
                  args: const {'previous': true}),
              button('Következő', 'next',
                  enabled: !busy && choices.isNotEmpty,
                  args: const {'previous': false}),
              button('Véletlen', 'random', enabled: !busy && choices.isNotEmpty),
              button(favorite ? '★ Kedvenc' : '☆ Kedvenc', 'favorite',
                  enabled: !busy && selected.isNotEmpty),
            ]),
            const SizedBox(height: 8),
            check('Preset rögzítése', 'locked', 'pin'),
            check('Automatikus véletlen váltás', 'random', 'shuffle'),
            check('Csak kedvencek', 'favoritesOnly', 'onlyFavorites'),
            Wrap(spacing: 20, runSpacing: 4, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                const Text('Váltás: '),
                DropdownButton<int>(
                    key: const ValueKey('visualization-interval'),
                    value: interval,
                    isDense: true,
                    style: TextStyle(
                        color: widget.skin?.playlistCurrent ?? _silver,
                        fontSize: 12),
                    items: [
                      for (final seconds in [10, 30, 60, 120, 300])
                        DropdownMenuItem(
                            value: seconds, child: Text('$seconds s')),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => unawaited(
                            _run('settings', {'seconds': value}))),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                const Text('FPS: '),
                DropdownButton<int>(
                    key: const ValueKey('visualization-fps'),
                    value: fps,
                    isDense: true,
                    style: TextStyle(
                        color: widget.skin?.playlistCurrent ?? _silver,
                        fontSize: 12),
                    items: [
                      for (final value in [15, 30, 60])
                        DropdownMenuItem(value: value, child: Text('$value')),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => unawaited(
                            _run('settings', {'frameRate': value}))),
              ]),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 4, runSpacing: 4, children: [
              button('.milk hozzáadása…', 'importFiles', enabled: !busy),
              button('Presetmappa hozzáadása…', 'importFolder', enabled: !busy),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 4, runSpacing: 4, children: [
              button('Megnyitás', 'open', enabled: !opened && !busy),
              button('Bezárás', 'close',
                  enabled: (opened || busy) && !_closing),
              button('Teljes képernyő', 'fullscreen', enabled: opened && !busy),
            ]),
            if (busy)
              const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Művelet folyamatban…',
                      style: TextStyle(fontSize: 11))),
            if (error.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SelectableText(error,
                      style: const TextStyle(
                          fontSize: 12, color: Colors.orangeAccent))),
            const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                    'N/P: előző/következő · R: véletlen · L: rögzítés\n'
                    'S: kedvenc · F/F11: teljes képernyő · Escape: vissza',
                    style: TextStyle(fontSize: 11, height: 1.4))),
            if (_bounded(data['gpu']).isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SelectableText(_bounded(data['gpu'], 512),
                      style: const TextStyle(fontSize: 11))),
          ],
        ),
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
    final entries = widget.entries
        .skip(widget.entries.length > 1000 ? widget.entries.length - 1000 : 0)
        .toList(growable: false);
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
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center,
              children: [
            Text('${entries.length} bejegyzés'),
            TextButton(
                onPressed: _busy || entries.isEmpty
                    ? null
                    : () => unawaited(_run(() async {
                          if (widget.onCopy != null) {
                            await widget.onCopy!(text);
                          } else {
                            await Clipboard.setData(ClipboardData(text: text));
                          }
                        })),
                child: const Text('Másolás')),
            TextButton(
                onPressed: _busy || widget.onClear == null || entries.isEmpty
                    ? null
                    : () => unawaited(_run(widget.onClear!)),
                child: const Text('Törlés')),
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
                color: widget.skin?.playlistBackground ?? _background,
                border: Border.all(color: _silver.withValues(alpha: 0.3)),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(6),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SelectableText(
                    entries.isEmpty ? 'Nincs naplóbejegyzés.' : text,
                    style: TextStyle(
                        color: widget.skin?.playlistCurrent ?? _silver,
                        fontFamily: 'monospace',
                        fontSize: 12,
                        height: 1.4),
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
