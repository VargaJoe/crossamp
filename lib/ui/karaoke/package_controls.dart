// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'package:flutter/material.dart';
import '../../services/karaoke/lyrics.dart';
import '../../services/karaoke/lyric_draft.dart';
import '../feature_chrome.dart';

class PackageControls extends StatefulWidget {
  const PackageControls(
      {super.key,
      required this.state,
      required this.selected,
      required this.send,
      required this.play,
      required this.position,
      required this.busy});
  final Map<String, dynamic> state;
  final String? selected;
  final bool busy;
  final int? position;
  final Future<void> Function(String, Map<String, dynamic>) send;
  final Future<void> Function() play;
  @override
  State<PackageControls> createState() => _Packages();
}

class _Packages extends State<PackageControls>
    with AutomaticKeepAliveClientMixin {
  final _title = TextEditingController(), _text = TextEditingController();
  bool _include = true, _follow = false;
  double _at = 0;
  double? _gain;
  String? _job, _original, _warning;
  LyricSheet? _sheet;
  Map<String, dynamic> get info => widget.state;
  Map? get review => info['review'] as Map?;
  @override
  bool get wantKeepAlive => _job != null;
  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(PackageControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) _gain = null;
    _sync();
  }

  void _sync() {
    final draft = review;
    if (draft?['id'] != _job) {
      _job = draft?['id'] as String?;
      _title.text = draft?['title'] as String? ?? '';
      _include = draft?['guide'] == true;
      _at = 0;
      _follow = false;
      _original = null;
      updateKeepAlive();
    }
    if (draft != null && _original != draft['lyrics']) {
      _original = draft['lyrics'] as String;
      _text.text = _original!;
      _parse();
    }
  }

  void _parse() {
    _sheet = null;
    _warning = null;
    if (_text.text.trim().isEmpty) return;
    try {
      final sheet = LyricSheet.parse(utf8.encode(_text.text));
      _sheet = sheet;
      if (sheet.warnings.isNotEmpty) {
        _warning = sheet.warnings.first;
      } else if (sheet.cues.any(
          (c) => c.timeMs < 0 || c.timeMs >= (review!['durationMs'] as int))) {
        _warning = 'A line starts outside the recording.';
      }
    } on FormatException catch (e) {
      _warning = e.message;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(String op, [Map<String, dynamic> args = const {}]) =>
      widget.send(op, {'id': widget.selected, 'job': _job, ...args});
  Future<void> _create() async {
    final id = widget.selected;
    final mode = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
                title: const Text('Create karaoke version'),
                children: [
                  const Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                      child: Text(
                          'Local only · One song up to 30 minutes. Allow up to 660 MiB for stems and another 661 MiB for the package.')),
                  for (final entry in const {
                    'manual': [
                      'Backing only',
                      'Use the selected file as an instrumental.'
                    ],
                    'pair': [
                      'Add a vocal stem…',
                      'Choose a separate vocal file with the same length and starting point.'
                    ],
                    'center': [
                      'Separate center vocals · Experimental',
                      'Stereo only. Centered instruments may leak into the guide. Wide vocals may remain in the backing.'
                    ]
                  }.entries)
                    SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, entry.key),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(entry.value.first,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold)),
                              Text(entry.value.last)
                            ])),
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'))
                ]));
    if (mounted && mode != null && widget.selected == id) {
      await _run('prepare', {'mode': mode});
    }
  }

  Future<void> _install() async {
    final accept = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Install offline transcription?'),
                content: const SingleChildScrollView(
                    child: Text(
                        'Download about 82 MB from GitHub and Hugging Face. CrossAmp verifies whisper.cpp 1.8.2 for Windows x64 and the multilingual Whisper tiny model. After installation, processing runs on your PC. No song is uploaded. Singing may produce inaccurate or missing lines.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Download'))
                ]));
    if (mounted && accept == true) await _run('install');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final phase = info['phase'];
    final progress = (info['progress'] as num? ?? 0).toDouble();
    final color = CrossAmpFeatureScope.of(context).palette.accent;
    final draft = review;
    final gain = info['guide'] as double?;
    final songs = (info['songs'] as List? ?? const []).whereType<Map>();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (phase != null) ...[
        Text('$phase${progress > 0 ? ' · ${(progress * 100).floor()}%' : ''}'),
        const SizedBox(height: 6),
        LinearProgressIndicator(
            value: progress > 0 ? progress : null, color: color),
        if (phase == 'Preparing stems')
          const Text('30 minutes maximum · Up to 660 MiB of temporary audio'),
        if (info['canCancel'] == true)
          TextButton(
              onPressed: () => _run('cancel'), child: const Text('Cancel job')),
      ] else if (draft == null) ...[
        if (gain != null) ...[
          Text('Guide vocal  ${((_gain ?? gain) * 100).round()}%',
              style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          Slider(
              value: _gain ?? gain,
              divisions: 100,
              onChanged: (v) => setState(() => _gain = v),
              onChangeEnd: (v) async {
                final id = widget.selected;
                await _run('guide', {'gain': v});
                if (mounted && widget.selected == id) {
                  setState(() => _gain = null);
                }
              }),
        ],
        OutlinedButton(
            onPressed: () => _run('open'),
            child: const Text('Open karaoke package…')),
        if (songs.isNotEmpty)
          DropdownButton<String>(
              isExpanded: true,
              hint: Text('Saved on this device (${songs.length})'),
              items: [
                for (final s in songs)
                  DropdownMenuItem(
                      value: s['id'] as String,
                      child: Text(s['title'] as String,
                          maxLines: 1, overflow: TextOverflow.ellipsis))
              ],
              onChanged: (v) {
                if (v != null) _run('select', {'id': v});
              }),
        if (info['windows'] == true) ...[
          FilledButton(
              onPressed:
                  info['canCreate'] == true && !widget.busy ? _create : null,
              child: const Text('Create karaoke version…')),
          const Text(
              'Use the selected local song and its saved lyrics. Maximum 30 minutes.'),
        ] else
          const Text(
              'Open a .crossamp-karaoke.zip prepared on Windows. The song stays available offline.'),
      ] else
        ..._review(draft),
      for (final s in [info['error'], info['notice']].whereType<String>())
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(liveRegion: true, child: Text(s))),
    ]);
  }

  List<Widget> _review(Map draft) {
    final end = (draft['durationMs'] as int).clamp(1, 1800000);
    final following =
        _follow && draft['selected'] == true && widget.position != null;
    final ms = (following ? widget.position! : _at.round()).clamp(0, end);
    final cues = _sheet?.cues ?? const <LyricCue>[];
    final index = cues.lastIndexWhere((c) => c.timeMs <= ms);
    return [
      Text(
          'Review · ${lyricTime(end)} · ${((draft['bytes'] as int) / 1048576).toStringAsFixed(1)} MiB'),
      TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Package title')),
      if (draft['guide'] == true)
        CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _include,
            onChanged: (v) => setState(() => _include = v == true),
            title: const Text('Include guide vocal')),
      if (draft['guide'] == true &&
          _original == '' &&
          _text.text.trim().isEmpty)
        info['installed'] == true
            ? OutlinedButton(
                onPressed: () => _run('transcribe'),
                child: const Text('Draft lyrics locally…'))
            : OutlinedButton(
                onPressed: _install,
                child: const Text('Install offline transcription…')),
      TextField(
          controller: _text,
          minLines: 3,
          maxLines: 7,
          keyboardType: TextInputType.multiline,
          decoration: const InputDecoration(
              labelText: 'Lyrics · optional',
              hintText: '[00:02.500]First line'),
          onChanged: (_) => setState(_parse)),
      if (_warning != null) Text(_warning!),
      if (_sheet != null && !_sheet!.timed)
        const Text(
            'Plain text has no timing. Add [mm:ss.xxx] before each line for automatic highlighting.'),
      if (cues.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Timing preview · ${lyricTime(ms)}'),
        Text(index < 0 ? 'Waiting for the first line…' : cues[index].text,
            style: const TextStyle(fontWeight: FontWeight.bold)),
        if (index + 1 < cues.length) Text(cues[index + 1].text),
        Slider(
            value: ms.toDouble(),
            max: end.toDouble(),
            onChanged: (v) => setState(() {
                  _follow = false;
                  _at = v;
                })),
        if (draft['selected'] == true)
          TextButton(
              onPressed: () async {
                setState(() => _follow = true);
                await widget.play();
              },
              child: const Text('Follow source playback')),
      ],
      const Text(
          'Check the text and timestamps. Saving creates a new file. Closing the operator discards this draft.'),
      FilledButton(
          onPressed: _warning == null
              ? () => _run('save', {
                    'title': _title.text,
                    'lyrics': _text.text,
                    'includeGuide': _include
                  })
              : null,
          child: const Text('Approve and save package…')),
      TextButton(
          onPressed: () => _run('discard'), child: const Text('Discard draft')),
    ];
  }
}
