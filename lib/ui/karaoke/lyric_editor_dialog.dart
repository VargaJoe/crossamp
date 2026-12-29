// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:io';

import 'package:flutter/material.dart';

import '../../services/karaoke/lyric_draft.dart';
import '../../services/karaoke/lyrics.dart';
import '../feature_chrome.dart';

class LyricEditorDialog extends StatefulWidget {
  const LyricEditorDialog({
    super.key,
    required this.trackTitle,
    required this.draft,
    required this.onPlayPause,
    required this.onStamp,
    required this.onSave,
    required this.onExport,
  });

  final String trackTitle;
  final LyricDraft draft;
  final Future<void> Function() onPlayPause;
  final Future<int> Function() onStamp;
  final Future<void> Function(String) onSave;
  final Future<bool> Function(String) onExport;

  @override
  State<LyricEditorDialog> createState() => _LyricEditorDialogState();
}

class _LyricEditorDialogState extends State<LyricEditorDialog> {
  static const _rowHeight = 52.0;
  final _scroll = ScrollController();
  List<DraftLine> get _lines => widget.draft.lines;
  late final _hasWords = _lines.any((line) => line.words.isNotEmpty);
  late int _selected =
      _lines.indexWhere((line) => line.timeMs == null).clamp(0, _lines.length);
  bool _dirty = false, _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final viewport = _scroll.position;
      final top = _selected * _rowHeight;
      if (top < viewport.pixels ||
          top + _rowHeight > viewport.pixels + viewport.viewportDimension) {
        _scroll.jumpTo((top - viewport.viewportDimension / 3)
            .clamp(0.0, viewport.maxScrollExtent));
      }
    });
  }

  void _change(int index, VoidCallback update) {
    setState(() {
      update();
      _dirty = true;
      _message = null;
      _selected = _lines.isEmpty ? 0 : index.clamp(0, _lines.length - 1);
    });
    _reveal();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await operation();
    } on FileSystemException {
      _message =
          'Could not write the file. Choose a new name and check access.';
    } on FormatException catch (error) {
      _message = error.message;
    } catch (error) {
      _message = '$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stamp() => _run(() async {
        final time = await widget.onStamp();
        if (!mounted || _lines.isEmpty) return;
        final line = _lines[_selected];
        _change(_selected + 1,
            () => _lines[_selected] = line.edit(line.text, time));
      });

  Future<void> _save() => _run(() async {
        await widget.onSave(widget.draft.encode(export: false));
        if (mounted) Navigator.of(context).pop();
      });

  Future<void> _export() => _run(() async {
        if (await widget.onExport(widget.draft.encode(export: true))) {
          _message = 'Exported a new LRC. Save in app to use it here.';
        }
      });

  Future<bool> _confirm(String title, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<void> _close() async {
    if (_busy) return;
    if (_dirty && !await _confirm('Discard unsaved edits?', 'Discard')) return;
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (await _confirm('Delete line ${_selected + 1}?', 'Delete') && mounted) {
      _change(_selected, () => _lines.removeAt(_selected));
    }
  }

  Future<void> _edit({bool insert = false, bool above = false}) async {
    if (insert && _lines.length >= LyricSheet.maxCues) {
      setState(() => _message = 'Lyrics are limited to 10,000 lines.');
      return;
    }
    final index =
        insert && !above && _lines.isNotEmpty ? _selected + 1 : _selected;
    final result = await showDialog<DraftLine>(
      context: context,
      builder: (_) => _LineDialog(line: insert ? null : _lines[index]),
    );
    if (!mounted || result == null) return;
    _change(index, () {
      if (insert) {
        _lines.insert(index, result);
      } else {
        _lines[index] = result;
      }
    });
  }

  Widget _row(BuildContext context, int index) {
    final line = _lines[index];
    final palette = CrossAmpFeatureScope.of(context).palette;
    final selected = _selected == index;
    return Material(
      color: selected ? palette.selected : palette.surfaceSoft,
      child: InkWell(
        onTap: _busy ? null : () => setState(() => _selected = index),
        child: Row(children: [
          const SizedBox(width: 8),
          Semantics(
            selected: selected,
            label: 'Line ${index + 1}',
            child: Text(
                line.timeMs == null ? '--:--.---' : lyricTime(line.timeMs!),
                style: TextStyle(
                    color: selected ? palette.accent : palette.muted)),
          ),
          const SizedBox(width: 10),
          Expanded(
              child: Text(line.text.isEmpty ? 'Instrumental break' : line.text,
                  maxLines: 2, overflow: TextOverflow.ellipsis)),
          IconButton(
            tooltip: 'Edit line ${index + 1}',
            onPressed: _busy
                ? null
                : () {
                    setState(() => _selected = index);
                    _edit();
                  },
            icon: const Icon(Icons.edit_outlined),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_busy && _lines.isNotEmpty;
    final palette = CrossAmpFeatureScope.of(context).palette;
    return PopScope(
      canPop: !_busy && !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Dialog(
        backgroundColor: palette.surface,
        insetPadding: const EdgeInsets.all(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 760),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(children: [
              Row(children: [
                Expanded(
                    child: Text('Edit lyrics · ${widget.trackTitle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.bold))),
                IconButton(
                    tooltip: 'Close editor',
                    onPressed: _busy ? null : _close,
                    icon: const Icon(Icons.close)),
              ]),
              if (_message != null || _hasWords)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 48),
                  child: SingleChildScrollView(
                      child: Semantics(
                          liveRegion: true,
                          child: Text(
                              _message ??
                                  'Edited lines and overlapping word intervals switch to line timing.',
                              style: TextStyle(color: palette.accent)))),
                ),
              Expanded(
                child: _lines.isEmpty
                    ? const Center(
                        child: Text('Add a line to start timing lyrics.'))
                    : Scrollbar(
                        controller: _scroll,
                        child: ListView.builder(
                            controller: _scroll,
                            itemExtent: _rowHeight,
                            itemCount: _lines.length,
                            itemBuilder: _row)),
              ),
              Row(children: [
                IconButton(
                    tooltip: 'Play or pause selected recording',
                    onPressed: _busy ? null : () => _run(widget.onPlayPause),
                    icon: const Icon(Icons.play_arrow)),
                Expanded(
                    child: FilledButton(
                        onPressed: enabled ? _stamp : null,
                        child: const Text('Stamp & next'))),
                IconButton(
                    tooltip: 'Add line',
                    onPressed: _busy ? null : () => _edit(insert: true),
                    icon: const Icon(Icons.add)),
                PopupMenuButton<String>(
                  enabled: enabled,
                  tooltip: 'Line actions',
                  onSelected: (value) => value == 'delete'
                      ? _delete()
                      : _edit(insert: true, above: true),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                        value: 'above', child: Text('Insert line above')),
                    PopupMenuItem(value: 'delete', child: Text('Delete line')),
                  ],
                ),
              ]),
              Row(children: [
                Expanded(
                    child: TextButton(
                        onPressed: enabled ? _export : null,
                        child: const Text('Export new LRC…'))),
                Expanded(
                    child: OutlinedButton(
                        onPressed: enabled ? _save : null,
                        child: const Text('Save in app'))),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class _LineDialog extends StatefulWidget {
  const _LineDialog({required this.line});
  final DraftLine? line;

  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  late final _text = TextEditingController(text: widget.line?.text);
  late final _time = TextEditingController(
      text: widget.line?.timeMs == null ? '' : lyricTime(widget.line!.timeMs!));
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _time.dispose();
    super.dispose();
  }

  void _apply() {
    final stamp = _time.text.trim();
    int? ms;
    if (stamp.isNotEmpty) {
      final match = RegExp(r'^(-?)(\d{1,7}):([0-5]\d)(?:\.(\d{1,3}))?$')
          .firstMatch(stamp);
      if (match == null) {
        setState(() => _error = 'Use mm:ss or mm:ss.SSS.');
        return;
      }
      ms = int.parse(match[2]!) * 60000 +
          int.parse(match[3]!) * 1000 +
          int.parse((match[4] ?? '').padRight(3, '0'));
      if (match[1] == '-') ms = -ms;
      if (ms < -86400000 || ms >= 60000060000) {
        setState(() => _error = 'Time outside the LRC range.');
        return;
      }
    }
    Navigator.pop(
        context, (widget.line ?? const DraftLine('')).edit(_text.text, ms));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(widget.line == null ? 'Add line' : 'Edit line'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: _text,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Lyric text')),
          TextField(
              controller: _time,
              onSubmitted: (_) => _apply(),
              decoration: InputDecoration(
                  labelText: 'Time (mm:ss.SSS)',
                  errorText: _error,
                  helperText: 'Leave blank to stamp later.')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(onPressed: _apply, child: const Text('Apply')),
        ],
      );
}
