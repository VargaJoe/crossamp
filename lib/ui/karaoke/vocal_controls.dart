// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'package:flutter/material.dart';

import '../feature_chrome.dart';

class VocalControls extends StatefulWidget {
  const VocalControls({super.key, required this.state, required this.send});

  final Map<String, dynamic> state;
  final Future<void> Function(String, Map<String, dynamic>) send;

  @override
  State<VocalControls> createState() => _VocalControlsState();
}

String _elapsed(Map state) {
  final seconds = (state['frames'] as int? ?? 0) ~/ 48000;
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(seconds ~/ 3600)}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
}

class _VocalControlsState extends State<VocalControls>
    with AutomaticKeepAliveClientMixin {
  String? _selected, _error;
  bool _pending = false;
  final _draft = <String, double>{};

  Map<String, dynamic> get _state => widget.state;
  bool get _active => _state['active'] == true;
  bool get _recording => _state['recording'] == true;
  bool get _canRecord => _active && !_recording && _state['canRecord'] == true;

  // An operator may scroll to the transport while an input request is pending.
  @override
  bool get wantKeepAlive => _pending || _selected != null;

  @override
  void didUpdateWidget(VocalControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_active || oldWidget.state['deviceId'] != _state['deviceId']) {
      _draft.clear();
    }
  }

  Future<void> _send(String command,
      [Map<String, dynamic> args = const {}]) async {
    if (!mounted || _pending) return;
    setState(() {
      _pending = true;
      _error = null;
    });
    updateKeepAlive();
    try {
      await widget.send(command, args);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) {
        setState(() => _pending = false);
        updateKeepAlive();
      }
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<void> _monitor(bool on) async {
    final id = _state['deviceId'];
    if (on &&
        !await _confirm(
            'Use wired headphones',
            'Live monitoring plays your voice during music playback. Speakers can cause loud feedback. Turn the volume down first.',
            'Enable monitoring')) {
      return;
    }
    if (mounted && _active && _state['deviceId'] == id) {
      await _send('settings', {'monitor': on});
    }
  }

  Future<void> _record() async {
    final id = _state['deviceId'];
    final options = await showDialog<Map<String, dynamic>>(
        context: context, builder: (_) => const _RecordDialog());
    if (mounted && options != null && _canRecord && _state['deviceId'] == id) {
      await _send('record', options);
    }
  }

  Future<void> _discard(String id) async {
    if (await _confirm(
            'Discard interrupted take?',
            'This permanently deletes the unfinished audio for $id.',
            'Discard take') &&
        mounted &&
        !_active) {
      await _send('discard', {'id': id});
    }
  }

  Widget _button(String label, VoidCallback? action) => TextButton(
        onPressed: _pending ? null : action,
        style: TextButton.styleFrom(
            foregroundColor: CrossAmpFeatureScope.of(context).palette.accent),
        child: Text(label),
      );

  Widget _adjust(String key, String label, double max, double fallback) {
    final palette = CrossAmpFeatureScope.of(context).palette;
    final value = _draft[key] ??
        (_state[key] as num? ?? fallback).clamp(0, max).toDouble();
    String percent(double v) => '${(100 * v).round()}%';
    return Row(children: [
      SizedBox(width: 84, child: Text('$label  ${percent(value)}')),
      Expanded(
        child: Semantics(
          label: label,
          child: Slider(
            key: ValueKey('vocal-$key'),
            activeColor: palette.accent,
            inactiveColor: palette.line,
            value: value,
            max: max,
            divisions: (max * 100).round(),
            semanticFormatterCallback: percent,
            onChanged: _pending ? null : (v) => setState(() => _draft[key] = v),
            onChangeEnd: (v) {
              setState(() => _draft.remove(key));
              if (_active) _send('settings', {key: v});
            },
          ),
        ),
      ),
    ]);
  }

  Widget _input(Map<String, String> devices) {
    final selected = devices.containsKey(_selected) ? _selected : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: DropdownButton<String>(
            isExpanded: true,
            value: selected,
            hint: Text(devices.isEmpty ? 'No input found' : 'Select microphone',
                overflow: TextOverflow.ellipsis),
            items: [
              for (final device in devices.entries)
                DropdownMenuItem(
                    value: device.key,
                    child: Text(device.value,
                        maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _pending
                ? null
                : (id) {
                    setState(() => _selected = id);
                    updateKeepAlive();
                  },
          ),
        ),
        IconButton(
          tooltip: 'Refresh inputs and takes',
          onPressed: _pending ? null : () => _send('refresh'),
          icon: const Icon(Icons.refresh),
        ),
      ]),
      _button('Enable microphone',
          selected == null ? null : () => _send('enable', {'id': selected})),
    ]);
  }

  Widget _live(String name) {
    final palette = CrossAmpFeatureScope.of(context).palette;
    final muted = _state['muted'] == true;
    final monitoring = _state['monitor'] == true;
    final level = (_state['level'] as num? ?? 0).clamp(0, 1).toDouble();
    final dropouts = _state['dropouts'] as int? ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(
          semanticsLabel: 'Microphone input level',
          minHeight: 8,
          color: palette.accent,
          backgroundColor: palette.line,
          value: level,
        ),
      ),
      if (_recording)
        Text(
            '${_state['paused'] == true ? 'Recording paused' : 'Recording'}  ${_elapsed(_state)}',
            style:
                TextStyle(color: palette.accent, fontWeight: FontWeight.bold)),
      if (dropouts > 0) Text('Dropouts: $dropouts'),
      Wrap(spacing: 4, children: [
        _button(muted ? 'Unmute' : 'Mute',
            () => _send('settings', {'muted': !muted})),
        _button('Disable microphone', () => _send('disable')),
        if (_recording)
          _button('Stop recording', () => _send('finish'))
        else
          _button('Record…', _canRecord ? _record : null),
      ]),
      if (!_recording && !_canRecord)
        Text('Play a local track to record.',
            style: TextStyle(color: palette.muted)),
      _adjust('music', 'Music', 1, 1),
      _adjust('gain', 'Mic gain', 3, 1),
      _adjust('echo', 'Echo', .6, 0),
      _adjust('reverb', 'Reverb', .6, 0),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Live monitoring'),
        subtitle: Text(monitoring
            ? 'Use wired headphones during playback.'
            : 'You can record with monitoring off.'),
        value: monitoring,
        onChanged: _pending ? null : _monitor,
      ),
    ]);
  }

  Widget _take(Map take) {
    final id = take['id'] as String;
    final interrupted = take['partial'] == true;
    final dropouts = take['dropouts'] as int? ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(),
      Text(id, style: const TextStyle(fontWeight: FontWeight.w600)),
      Text([
        if (interrupted)
          'Interrupted'
        else if (take['incomplete'] == true)
          'Incomplete',
        _elapsed(take),
        if (dropouts > 0) 'Dropouts: $dropouts',
        'Compensation: ${take['compensationMs'] ?? 0} ms',
      ].join('   •   ')),
      Wrap(spacing: 4, children: [
        if (interrupted) ...[
          _button('Recover', () => _send('recover', {'id': id})),
          _button('Discard…', () => _discard(id)),
        ] else ...[
          if (take['dry'] == true)
            _button('Export dry WAV',
                () => _send('export', {'id': id, 'kind': 'dry'})),
          if (take['mix'] == true)
            _button('Export mix WAV',
                () => _send('export', {'id': id, 'kind': 'mix'})),
        ],
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final palette = CrossAmpFeatureScope.of(context).palette;
    final devices = {
      for (final d in (_state['devices'] as List? ?? const []).whereType<Map>())
        d['id'] as String: d['name'] as String,
    };
    final takes = (_state['takes'] as List? ?? const []).whereType<Map>();
    final status = !_active
        ? 'Microphone off'
        : _state['muted'] == true
            ? 'Microphone muted'
            : 'Microphone active';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
          liveRegion: true,
          child: Text(status,
              style: TextStyle(
                  color: _active ? palette.accent : palette.muted,
                  fontWeight: FontWeight.w600))),
      if (_pending) Text('Working…', style: TextStyle(color: palette.muted)),
      for (final message
          in [_error, _state['error'], _state['notice']].whereType<String>())
        if (message.isNotEmpty)
          Semantics(liveRegion: true, child: Text(message)),
      if (_active)
        _live(devices[_state['deviceId']] ?? 'Selected input')
      else
        _input(devices),
      if (takes.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Takes (${takes.length})',
            style: TextStyle(color: palette.accent)),
        if (_active)
          Text('Disable the microphone to export or recover a take.',
              style: TextStyle(color: palette.muted))
        else
          for (final take in takes) _take(take),
      ],
    ]);
  }
}

class _RecordDialog extends StatefulWidget {
  const _RecordDialog();

  @override
  State<_RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends State<_RecordDialog> {
  bool _dry = true, _mix = false;
  int _ms = 0;

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        title: const Text('Record a take'),
        content: SizedBox(
            width: 380,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                    'Save WAV files on this device. Choose one or both.'),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Dry microphone'),
                  value: _dry,
                  onChanged: (v) => setState(() => _dry = v!),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Music and vocals'),
                  value: _mix,
                  onChanged: (v) => setState(() => _mix = v!),
                ),
                Text('Input compensation: $_ms ms'),
                Slider(
                  key: const ValueKey('vocal-compensation'),
                  value: _ms.toDouble(),
                  max: 500,
                  divisions: 500,
                  semanticFormatterCallback: (v) => '${v.round()} milliseconds',
                  onChanged: (v) => setState(() => _ms = v.round()),
                ),
                const Text(
                    'Increase to move late vocals earlier. Seeking or changing track, key or tempo ends the take.'),
              ],
            )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          TextButton(
            onPressed: !_dry && !_mix
                ? null
                : () => Navigator.pop(context, <String, dynamic>{
                      'dry': _dry,
                      'mix': _mix,
                      'compensationMs': _ms,
                    }),
            child: const Text('Record'),
          ),
        ],
      );
}
