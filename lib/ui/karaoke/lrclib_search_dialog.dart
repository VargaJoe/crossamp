import 'dart:async';

import 'package:flutter/material.dart';

import '../crossamp_theme.dart';

/// Explicit online discovery and preview. The caller owns requests and storage.
class LrclibSearchDialog extends StatefulWidget {
  const LrclibSearchDialog({
    super.key,
    required this.trackTitle,
    required this.initialQuery,
    required this.trackDurationMs,
    required this.existingLyrics,
    required this.onSearch,
    required this.onPreview,
    required this.onSave,
    required this.onCancel,
  });

  final String trackTitle;
  final String initialQuery;
  final int trackDurationMs;
  final bool existingLyrics;
  final Future<List<Map<String, dynamic>>> Function(String) onSearch;
  final Future<Map<String, dynamic>> Function(int) onPreview;
  final Future<void> Function(int id, int ticket, bool plain) onSave;
  final Future<void> Function() onCancel;

  @override
  State<LrclibSearchDialog> createState() => _LrclibSearchDialogState();
}

enum _Request { search, preview, save }

class _LrclibSearchDialogState extends State<LrclibSearchDialog> {
  late final TextEditingController _query;
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _results = const [];
  Map<String, dynamic>? _selected;
  Map<String, dynamic>? _preview;
  _Request? _request;
  String? _error;
  bool _searched = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: widget.initialQuery);
  }

  @override
  void dispose() {
    ++_epoch;
    _query.dispose();
    _scroll.dispose();
    // A route can also close via Back or the modal barrier. Cancellation errors
    // must never become unhandled asynchronous errors after disposal.
    unawaited(_cancelQuietly());
    super.dispose();
  }

  Future<void> _cancelQuietly() async {
    try {
      await widget.onCancel();
    } catch (_) {
      // Cancellation is best effort; epochs still reject late completions.
    }
  }

  bool _current(int epoch) => mounted && epoch == _epoch;

  Future<void> _search() async {
    if (_request == _Request.save) return;
    FocusScope.of(context).unfocus();
    final query = _query.text.trim();
    final wasPending = _request != null;
    final epoch = ++_epoch;
    setState(() {
      _results = const [];
      _selected = null;
      _preview = null;
      _searched = false;
      _error = query.isEmpty ? 'Enter an artist or song title.' : null;
      _request = query.isEmpty ? null : _Request.search;
    });
    if (wasPending) await _cancelQuietly();
    if (query.isEmpty || !_current(epoch)) return;
    try {
      final results = await widget.onSearch(query);
      if (!_current(epoch)) return;
      setState(() {
        _results = results;
        _searched = true;
        _request = null;
      });
    } catch (error) {
      if (!_current(epoch)) return;
      setState(() {
        _request = null;
        _error = _failure(error, 'search for lyrics');
      });
    }
  }

  Future<void> _select(Map<String, dynamic> result) async {
    if (_request == _Request.save) return;
    final id = _id(result);
    if (id == null) return;
    final wasPending = _request != null;
    final epoch = ++_epoch;
    setState(() {
      _selected = result;
      _preview = null;
      _error = null;
      _request = _Request.preview;
    });
    if (wasPending) await _cancelQuietly();
    if (!_current(epoch)) return;
    try {
      final preview = await widget.onPreview(id);
      if (!_current(epoch)) return;
      setState(() {
        _preview = preview;
        _request = null;
      });
    } catch (error) {
      if (!_current(epoch)) return;
      setState(() {
        _request = null;
        _error = _failure(error, 'load this preview');
      });
    }
  }

  Future<void> _save(bool plain) async {
    final selected = _selected;
    final preview = _preview;
    if (_request != null || selected == null || preview == null) return;
    final id = _id(selected);
    final ticket = preview['ticket'];
    if (id == null || ticket is! int || !_canSave(plain)) return;
    final epoch = ++_epoch;
    setState(() {
      _error = null;
      _request = _Request.save;
    });
    try {
      await widget.onSave(id, ticket, plain);
      if (!mounted || epoch != _epoch) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!_current(epoch)) return;
      setState(() {
        _request = null;
        _error = _failure(error, 'save these lyrics');
      });
    }
  }

  Future<void> _cancelRequest() async {
    ++_epoch;
    setState(() {
      _request = null;
      _preview = null;
      _error = 'Request canceled. You can search or select a result again.';
    });
    await _cancelQuietly();
  }

  void _close() {
    ++_epoch;
    Navigator.of(context).pop(false);
  }

  int? _id(Map<String, dynamic> value) =>
      value['id'] is int ? value['id'] as int : null;

  String _text(Object? value) => value is String ? value : '';

  bool get _instrumental =>
      _preview?['instrumental'] == true || _selected?['instrumental'] == true;

  bool _canSave(bool plain) =>
      !_instrumental &&
      _preview?['ticket'] is int &&
      _text(_preview?[plain ? 'plainLyrics' : 'syncedLyrics'])
          .trim()
          .isNotEmpty;

  String _failure(Object error, String action) {
    // Provider/internal details can contain URLs or source paths. Expose only
    // user-actionable categories, never the raw exception string.
    final message = error.toString().toLowerCase();
    if (message.contains('the selected recording changed')) {
      return 'The selected recording changed. Open lyrics search again.';
    }
    if (message.contains('lyrics preview changed')) {
      return 'Lyrics preview changed. Select the result again.';
    }
    if (message.contains('429') ||
        message.contains('rate limit') ||
        message.contains('limiting requests') ||
        message.contains('too many requests')) {
      return 'LRCLIB is busy. Please wait a little and try again.';
    }
    if (message.contains('timeout') ||
        message.contains('timed out') ||
        message.contains('too long to respond')) {
      return 'LRCLIB took too long to respond. Please try again.';
    }
    if (message.contains('socket') ||
        message.contains('network') ||
        message.contains('could not connect') ||
        message.contains('connection') ||
        message.contains('offline')) {
      return 'Could not reach LRCLIB. Check your connection and try again.';
    }
    return 'Could not $action. Please try again.';
  }

  String _duration(num seconds) {
    final rounded = seconds.round();
    return '${rounded ~/ 60}:${(rounded % 60).toString().padLeft(2, '0')}';
  }

  String _durationSummary(Map<String, dynamic> result) {
    final duration = result['duration'];
    if (duration is! num || !duration.isFinite || duration < 0) {
      return 'Duration unavailable';
    }
    final summary = 'Duration ${_duration(duration)}';
    if (widget.trackDurationMs <= 0) return summary;
    final difference = duration - widget.trackDurationMs / 1000;
    final delta = difference.abs().toStringAsFixed(1);
    if (difference.abs() < .05) return '$summary · same as this recording';
    final direction = difference > 0 ? 'longer' : 'shorter';
    final mismatch = difference.abs() > 2 ? ' · Large duration difference' : '';
    return '$summary · $delta s $direction than this recording$mismatch';
  }

  Widget _result(Map<String, dynamic> result) {
    final artist = _text(result['artistName']);
    final album = _text(result['albumName']);
    final types = result['instrumental'] == true
        ? 'Instrumental'
        : [
            if (result['hasSyncedLyrics'] == true) 'Timed LRC',
            if (result['hasPlainLyrics'] == true) 'Plain lyrics',
            if (result['hasSyncedLyrics'] != true &&
                result['hasPlainLyrics'] != true)
              'No lyrics',
          ].join(' · ');
    return Card(
      color: _id(_selected ?? const {}) == _id(result)
          ? CrossAmpTheme.selected
          : CrossAmpTheme.surfaceSoft,
      child: InkWell(
        key: ValueKey('lrclib-result-${_id(result)}'),
        onTap: _request == _Request.save ? null : () => _select(result),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_text(result['trackName']),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              if (artist.isNotEmpty) Text(artist),
              if (album.isNotEmpty) Text('Album: $album'),
              Text(_durationSummary(result)),
              Text(types, style: const TextStyle(color: CrossAmpTheme.muted)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lyricsPreview(String title, String text, String key) {
    const limit = 16000;
    final clipped = text.length > limit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          height: 200,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: CrossAmpTheme.background,
            border: Border.all(color: CrossAmpTheme.line),
          ),
          child: SingleChildScrollView(
            primary: false,
            child: SelectableText(
              clipped ? text.substring(0, limit) : text,
              key: ValueKey(key),
              style: const TextStyle(color: CrossAmpTheme.text, height: 1.5),
            ),
          ),
        ),
        if (clipped)
          const Text('Preview shortened. Saving keeps the complete lyrics.'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final synced = _text(_preview?['syncedLyrics']);
    final plain = _text(_preview?['plainLyrics']);
    final saving = _request == _Request.save;
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 780),
        child: SizedBox(
          width: 820,
          child: Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Find lyrics on LRCLIB',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text('For: ${widget.trackTitle}'),
                  if (widget.trackDurationMs > 0)
                    Text('This recording: '
                        '${_duration(widget.trackDurationMs / 1000)}'),
                  const SizedBox(height: 12),
                  const Text('Your search text is sent to LRCLIB. '
                      'Audio files stay on this device.'),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('lrclib-query'),
                    controller: _query,
                    enabled: !saving,
                    maxLines: 2,
                    minLines: 1,
                    decoration: const InputDecoration(
                      labelText: 'Artist and title',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        key: const ValueKey('lrclib-search'),
                        onPressed: saving ? null : _search,
                        child: const Text('Search'),
                      ),
                      if (_request != null)
                        TextButton(
                          onPressed: _cancelRequest,
                          child: const Text('Cancel request'),
                        ),
                    ],
                  ),
                  if (_request != null) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(switch (_request!) {
                      _Request.search => 'Searching LRCLIB…',
                      _Request.preview => 'Loading lyrics preview…',
                      _Request.save => 'Saving lyrics…',
                    }),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Semantics(liveRegion: true, child: Text(_error!)),
                  ],
                  if (_searched && _results.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child:
                          Text('No results. Try a different artist or title.'),
                    ),
                  if (_results.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text('Select a result to preview its lyrics. '
                        'Check the artist, album and duration before saving.'),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 240,
                      child: ListView.builder(
                        key: const ValueKey('lrclib-results'),
                        primary: false,
                        itemCount: _results.length,
                        itemBuilder: (_, index) => _result(_results[index]),
                      ),
                    ),
                  ],
                  if (_selected != null) ...[
                    const SizedBox(height: 16),
                    Text('Selected: ${_text(_selected!['trackName'])}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text(_durationSummary(_preview ?? _selected!)),
                    if (_preview == null && _request == null)
                      TextButton(
                        onPressed: () => _select(_selected!),
                        child: const Text('Retry preview'),
                      ),
                  ],
                  if (_preview != null) ...[
                    if (_instrumental)
                      const Text('This result is marked instrumental. '
                          'There are no lyrics to save.')
                    else if (synced.trim().isEmpty && plain.trim().isEmpty)
                      const Text('No lyrics are available for this result.'),
                    if (synced.trim().isNotEmpty)
                      _lyricsPreview(
                          'Timed LRC preview', synced, 'lrclib-timed-preview'),
                    if (plain.trim().isNotEmpty) ...[
                      _lyricsPreview('Plain lyrics (untimed fallback)', plain,
                          'lrclib-plain-preview'),
                      const Text(
                          'Plain lyrics have no karaoke synchronization.'),
                    ],
                    const SizedBox(height: 16),
                    if (widget.existingLyrics)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text('Saving replaces the lyrics already saved '
                            'for this track.'),
                      ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        if (_canSave(false))
                          FilledButton(
                            key: const ValueKey('lrclib-save-timed'),
                            onPressed:
                                _request == null ? () => _save(false) : null,
                            child: Text(widget.existingLyrics
                                ? 'Replace saved LRC'
                                : 'Save LRC for this track'),
                          ),
                        if (_canSave(true))
                          OutlinedButton(
                            key: const ValueKey('lrclib-save-plain'),
                            onPressed:
                                _request == null ? () => _save(true) : null,
                            child: Text(widget.existingLyrics
                                ? 'Replace with plain lyrics (untimed)'
                                : 'Save plain lyrics (untimed)'),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextButton(onPressed: _close, child: const Text('Cancel')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
