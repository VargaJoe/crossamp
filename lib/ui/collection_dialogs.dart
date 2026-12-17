// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/collection_file_editor.dart';
import '../services/media_library.dart';
import 'feature_chrome.dart';

String smartFieldLabel(SmartField f) => switch (f) {
      SmartField.playCount => 'Play count',
      SmartField.skipCount => 'Skip count',
      SmartField.lastPlayedDays => 'Days since last played',
      _ => '${f.name[0].toUpperCase()}${f.name.substring(1)}'
    };
String smartOperatorLabel(SmartOperator op) => switch (op) {
      SmartOperator.contains => 'contains',
      SmartOperator.equals => 'equals',
      SmartOperator.atLeast => 'at least',
      SmartOperator.atMost => 'at most',
      SmartOperator.never => 'never played'
    };

Future<String?> editSmartPlaylist(BuildContext context, MediaLibrary library,
        {SmartPlaylist? initial}) =>
    showDialog<String>(
        context: context,
        builder: (_) => _SmartEditor(library: library, initial: initial));

class _SmartEditor extends StatefulWidget {
  const _SmartEditor({required this.library, this.initial});
  final MediaLibrary library;
  final SmartPlaylist? initial;
  @override
  State<_SmartEditor> createState() => _SmartEditorState();
}

class _SmartEditorState extends State<_SmartEditor> {
  late final _name =
      TextEditingController(text: widget.initial?.name ?? 'Highly rated');
  late final _limit =
      TextEditingController(text: '${widget.initial?.limit ?? 1000}');
  late final _rules = List<SmartRule>.of(widget.initial?.rules ??
      [
        const SmartRule(SmartField.rating, SmartOperator.atLeast, '4'),
        const SmartRule(SmartField.available, SmartOperator.equals, 'true')
      ]);
  late bool _all = widget.initial?.matchAll ?? true;
  late SmartOrder _order = widget.initial?.order ?? SmartOrder.title;
  String? _error;
  bool _busy = false;
  @override
  void dispose() {
    _name.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await widget.library.saveSmartList(_name.text, _rules,
          id: widget.initial?.id,
          matchAll: _all,
          order: _order,
          limit: int.tryParse(_limit.text) ?? 0);
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => CrossAmpDialog(
          title: Text(
              widget.initial == null ? 'New smart list' : 'Edit smart list'),
          content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text(
                        'Rules update automatically as your collection and listening change. No AI or account is used.'),
                    TextField(
                        controller: _name,
                        maxLength: 100,
                        decoration: const InputDecoration(
                            labelText: 'Smart list name')),
                    DropdownButton<bool>(
                        isExpanded: true,
                        value: _all,
                        items: const [
                          DropdownMenuItem(
                              value: true, child: Text('Match all rules')),
                          DropdownMenuItem(
                              value: false, child: Text('Match any rule'))
                        ],
                        onChanged:
                            _busy ? null : (v) => setState(() => _all = v!)),
                    for (var i = 0; i < _rules.length; i++)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Expanded(
                                      child: DropdownButton<SmartField>(
                                          isExpanded: true,
                                          value: _rules[i].field,
                                          items: [
                                            for (final f in SmartField.values)
                                              DropdownMenuItem(
                                                  value: f,
                                                  child:
                                                      Text(smartFieldLabel(f)))
                                          ],
                                          onChanged: _busy
                                              ? null
                                              : (f) => setState(() {
                                                    _rules[i] = SmartRule(
                                                        f!,
                                                        SmartRule.operators(f)
                                                            .first,
                                                        SmartRule.booleanField(
                                                                f)
                                                            ? 'true'
                                                            : SmartRule
                                                                    .textField(
                                                                        f)
                                                                ? ''
                                                                : '0');
                                                  }))),
                                  IconButton(
                                      tooltip: 'Remove rule',
                                      onPressed: _busy
                                          ? null
                                          : () => setState(
                                              () => _rules.removeAt(i)),
                                      icon: const Icon(
                                          Icons.remove_circle_outline))
                                ]),
                                DropdownButton<SmartOperator>(
                                    isExpanded: true,
                                    value: _rules[i].operator,
                                    items: [
                                      for (final op in SmartRule.operators(
                                          _rules[i].field))
                                        DropdownMenuItem(
                                            value: op,
                                            child: Text(smartOperatorLabel(op)))
                                    ],
                                    onChanged: _busy
                                        ? null
                                        : (op) => setState(() => _rules[i] =
                                            SmartRule(_rules[i].field, op!,
                                                _rules[i].value))),
                                if (_rules[i].operator != SmartOperator.never)
                                  if (SmartRule.booleanField(_rules[i].field))
                                    DropdownButton<String>(
                                        isExpanded: true,
                                        value: _rules[i].value,
                                        items: const [
                                          DropdownMenuItem(
                                              value: 'true',
                                              child: Text('Yes')),
                                          DropdownMenuItem(
                                              value: 'false', child: Text('No'))
                                        ],
                                        onChanged: _busy
                                            ? null
                                            : (v) => setState(() => _rules[i] =
                                                SmartRule(_rules[i].field,
                                                    _rules[i].operator, v!)))
                                  else
                                    TextFormField(
                                        key: ValueKey(
                                            '$i:${_rules[i].field.name}:${_rules.length}'),
                                        initialValue: _rules[i].value,
                                        enabled: !_busy,
                                        maxLength: 500,
                                        keyboardType:
                                            SmartRule.textField(_rules[i].field)
                                                ? TextInputType.text
                                                : TextInputType.number,
                                        decoration: InputDecoration(
                                            labelText: SmartRule.textField(
                                                    _rules[i].field)
                                                ? 'Text'
                                                : 'Whole number'),
                                        onChanged: (v) => _rules[i] = SmartRule(
                                            _rules[i].field,
                                            _rules[i].operator,
                                            v))
                              ])),
                    TextButton.icon(
                        onPressed: _busy || _rules.length >= 16
                            ? null
                            : () => setState(() => _rules.add(const SmartRule(
                                SmartField.genre, SmartOperator.contains, ''))),
                        icon: const Icon(Icons.add),
                        label: const Text('Add rule')),
                    DropdownButton<SmartOrder>(
                        isExpanded: true,
                        value: _order,
                        items: const [
                          DropdownMenuItem(
                              value: SmartOrder.title,
                              child: Text('Order: title')),
                          DropdownMenuItem(
                              value: SmartOrder.rating,
                              child: Text('Order: highest rating')),
                          DropdownMenuItem(
                              value: SmartOrder.playCount,
                              child: Text('Order: most played')),
                          DropdownMenuItem(
                              value: SmartOrder.lastPlayed,
                              child: Text('Order: recently played'))
                        ],
                        onChanged:
                            _busy ? null : (v) => setState(() => _order = v!)),
                    TextField(
                        controller: _limit,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Maximum tracks (1–100000)')),
                    if (_error != null)
                      Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                  ]))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: _busy ? null : _save,
                child: const Text('Save smart list'))
          ]);
}

Future<void> showListeningHistory(BuildContext context, MediaLibrary library,
        {String? trackId}) =>
    showDialog<void>(
        context: context,
        builder: (_) => CrossAmpDialog(
                title: const Text('Listening history'),
                content: SizedBox(
                    width: 600,
                    height: 400,
                    child: AnimatedBuilder(
                        animation: library,
                        builder: (context, _) {
                          final rows = library.history
                              .where((r) =>
                                  trackId == null || r.trackId == trackId)
                              .toList();
                          if (rows.isEmpty) {
                            return const Text(
                                'No listening recorded yet. Adding tracks to the queue does not count as playback.');
                          }
                          return ListView.builder(
                              itemCount: rows.length,
                              itemBuilder: (_, i) {
                                final r = rows[i];
                                return ListTile(
                                    title: Text(
                                        library.track(r.trackId)?.title ??
                                            'Unavailable track'),
                                    subtitle: Text(
                                        '${r.outcome} · ${r.listenedMs ~/ 1000}s listened\n${r.startedAt.toLocal()}'),
                                    isThreeLine: true);
                              });
                        })),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'))
                ]));

Future<void> relinkLibraryTrack(
    BuildContext context, MediaLibrary library, LibraryTrack track) async {
  final replacement = await showDialog<String>(
      context: context,
      builder: (_) => _RelinkPicker(library: library, track: track));
  if (replacement != null) await library.relink(track.id, replacement);
}

class _RelinkPicker extends StatefulWidget {
  const _RelinkPicker({required this.library, required this.track});
  final MediaLibrary library;
  final LibraryTrack track;
  @override
  State<_RelinkPicker> createState() => _RelinkPickerState();
}

class _RelinkPickerState extends State<_RelinkPicker> {
  String _query = '';
  String? _selected;
  @override
  Widget build(BuildContext context) {
    final rows = widget.library
        .query(search: _query)
        .where(widget.library.available)
        .toList();
    return CrossAmpDialog(
        title: const Text('Relink unavailable track'),
        content: SizedBox(
            width: 600,
            height: 420,
            child: CustomScrollView(slivers: [
              SliverToBoxAdapter(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                        'Replace the location for “${widget.track.title}”. Its rating, history and playlist references are retained. Existing queued audio stays as imported.'),
                    const Text(
                        'Add and scan the new folder first if the replacement is not listed.'),
                    TextField(
                        decoration: const InputDecoration(
                            labelText: 'Search replacement'),
                        onChanged: (v) => setState(() => _query = v)),
                  ])),
              SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final t = rows[i];
                    return ListTile(
                        selected: _selected == t.id,
                        title: Text(t.title),
                        subtitle: Text(t.locator),
                        leading: Icon(_selected == t.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked),
                        onTap: () => setState(() => _selected = t.id));
                  })
            ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: _selected == null
                  ? null
                  : () => Navigator.pop(context, _selected),
              child: const Text('Use this replacement'))
        ]);
  }
}

Future<void> editLibraryTags(
        BuildContext context, MediaLibrary library, LibraryTrack track,
        {CollectionFileEditor? editor}) =>
    showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _TagEditor(
            library: library,
            track: track,
            editor: editor ?? CollectionFileEditor()));

class _TagEditor extends StatefulWidget {
  const _TagEditor(
      {required this.library, required this.track, required this.editor});
  final MediaLibrary library;
  final LibraryTrack track;
  final CollectionFileEditor editor;
  @override
  State<_TagEditor> createState() => _TagEditorState();
}

class _TagEditorState extends State<_TagEditor> {
  late final _title = TextEditingController(text: widget.track.title);
  late final _artist = TextEditingController(text: widget.track.artist);
  late final _album = TextEditingController(text: widget.track.album);
  late final _genre = TextEditingController(text: widget.track.genre);
  late final _year =
      TextEditingController(text: widget.track.year?.toString() ?? '');
  String? _art, _error;
  bool _removeArt = false, _busy = false;
  @override
  void dispose() {
    for (final c in [_title, _artist, _album, _genre, _year]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action,
      {bool close = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (close && mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
        final year =
            _year.text.trim().isEmpty ? null : int.tryParse(_year.text.trim());
        if (_year.text.trim().isNotEmpty &&
            (year == null || year < 1 || year > 9999)) {
          throw const FormatException(
              'Use a year from 1 to 9999 or leave it empty.');
        }
        await widget.editor.writeTags(widget.track,
            title: _title.text,
            artist: _artist.text,
            album: _album.text,
            genre: _genre.text,
            year: year,
            artworkPath: _art,
            removeArtwork: _removeArt);
        await widget.library.rescan(force: true);
      }, close: true);

  Future<void> _recover() async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => CrossAmpDialog(
                title: const Text('Recover interrupted file save?'),
                content: const Text(
                    'Restore the original backup retained by an interrupted tag save. This overwrites the current document with that backup. Use this only to recover the failed save.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Restore original'))
                ]));
    if (confirmed == true && mounted) {
      await _run(() async {
        await widget.editor.restoreWrite(widget.track);
        await widget.library.rescan(force: true);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_busy,
      child: CrossAmpDialog(
          title: const Text('Edit file tags and cover'),
          content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text(
                        'Save modifies this original media file. Rating and listening history are stored only in CrossAmp.'),
                    SelectableText(widget.track.locator),
                    for (final field in [
                      (controller: _title, label: 'Title'),
                      (controller: _artist, label: 'Artist'),
                      (controller: _album, label: 'Album'),
                      (controller: _genre, label: 'Genre'),
                      (controller: _year, label: 'Year')
                    ])
                      TextField(
                          controller: field.controller,
                          enabled: !_busy,
                          maxLength: field.label == 'Year' ? 4 : 500,
                          decoration: InputDecoration(labelText: field.label)),
                    if (Platform.isAndroid)
                      TextButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _run(() =>
                                  widget.editor.authorizeWrite(widget.track)),
                          icon: const Icon(Icons.lock_open),
                          label: const Text('Grant file write access')),
                    if (Platform.isAndroid)
                      TextButton(
                          onPressed: _busy ? null : _recover,
                          child: const Text('Recover interrupted save')),
                    Wrap(spacing: 8, children: [
                      TextButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                    final selected = await FilePicker.platform
                                        .pickFiles(
                                            type: FileType.custom,
                                            allowedExtensions: [
                                          'jpg',
                                          'jpeg',
                                          'png'
                                        ]);
                                    final path = selected?.files.single.path;
                                    if (path != null && mounted) {
                                      setState(() {
                                        _art = path;
                                        _removeArt = false;
                                      });
                                    }
                                  }),
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('Choose JPEG / PNG cover')),
                      TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _art = null;
                                    _removeArt = true;
                                  }),
                          child: const Text('Remove embedded cover')),
                      if (_art != null || _removeArt)
                        TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                      _art = null;
                                      _removeArt = false;
                                    }),
                            child: const Text('Keep existing cover'))
                    ]),
                    Text(_removeArt
                        ? 'Embedded cover will be removed.'
                        : _art == null
                            ? 'Existing embedded cover will be kept.'
                            : 'New cover: $_art'),
                    if (_error != null)
                      Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    if (_busy) const LinearProgressIndicator()
                  ]))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: _busy ? null : _save,
                child: const Text('Save tags to file'))
          ]));
}

Future<void> rateLibraryTrack(
    BuildContext context, MediaLibrary library, LibraryTrack track) async {
  final rating = await showDialog<int>(
      context: context,
      builder: (_) =>
          CrossAmpSimpleDialog(title: Text('Rate “${track.title}”'), children: [
            for (var i = 0; i <= 5; i++)
              SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, i),
                  child: Text(i == 0 ? 'Unrated' : '${'★' * i} ($i / 5)'))
          ]));
  if (rating != null) await library.setRating(track.id, rating);
}
