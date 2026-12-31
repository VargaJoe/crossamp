// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'package:flutter/material.dart';
import '../../services/karaoke/practice.dart';
import '../feature_chrome.dart';

class PracticeControls extends StatefulWidget {
  const PracticeControls(
      {super.key,
      required this.state,
      required this.busy,
      required this.times,
      required this.line,
      required this.delayMs,
      required this.position,
      required this.apply});
  final Map<String, dynamic> state;
  final bool busy;
  final List<double> times;
  final String Function(int index) line;
  final int delayMs;
  final Future<int> Function() position;
  final Future<void> Function(Practice settings) apply;

  @override
  State<PracticeControls> createState() => _PracticeControlsState();
}

class _PracticeControlsState extends State<PracticeControls> {
  int? _a, _tempo, _pitch;
  bool _reading = false;
  String? _error;
  bool get _enabled =>
      widget.state['available'] == true && !_reading && !widget.busy;
  int get _duration => widget.state['durationMs'] as int;
  Practice get _current => widget.state['settings'] is Map
      ? Practice.fromJson(widget.state['settings'] as Map)
      : const Practice();

  @override
  void didUpdateWidget(PracticeControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state['available'] != true) {
      _a = _tempo = _pitch = null;
      _error = null;
    }
  }

  String _time(int ms) =>
      '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}.${(ms % 1000).toString().padLeft(3, '0')}';

  Future<void> _send(Practice settings) async {
    if (!mounted || !_enabled) return;
    try {
      settings.validate(_duration);
      setState(() => _error = null);
      await widget.apply(settings);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _mark(bool first) async {
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final time = await widget.position();
      if (!mounted || widget.state['available'] != true) return;
      if (first) {
        if (_duration - time < 100) {
          throw StateError('Mark A earlier in the recording.');
        }
        setState(() => _a = time);
      } else if (_a != null) {
        final next = _current.withLoop(_a!, time);
        next.validate(_duration);
        setState(() {
          _reading = false;
          _a = null;
        });
        await _send(next);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _chooseLine() async {
    final times = widget.times;
    final delay = widget.delayMs;
    final duration = _duration;
    // The correction belongs to the recording. Display delay belongs only to
    // the screen and must never move the audio boundaries.
    int at(int i) => i >= times.length
        ? duration
        : (times[i].round() + delay).clamp(0, duration);
    final position = widget.state['positionMs'] as int;
    final current = times.lastIndexWhere((time) => time + delay <= position);
    final scroll = ScrollController(
        initialScrollOffset: (current - 1).clamp(0, times.length) * 64.0);
    final line = widget.line;
    final index = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Repeat a line'),
                contentPadding: const EdgeInsets.only(top: 8),
                content: SizedBox(
                    width: 440,
                    height: 320,
                    child: ListView.builder(
                        controller: scroll,
                        itemCount: times.length,
                        itemExtent: 64,
                        itemBuilder: (context, i) {
                          final valid = at(i + 1) - at(i) >= 100;
                          return ListTile(
                              selected: i == current,
                              enabled: valid,
                              title: Text(
                                  line(i).trim().isEmpty
                                      ? 'Instrumental break'
                                      : line(i),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                  '${_time(at(i))} – ${_time(at(i + 1))}',
                                  maxLines: 1),
                              onTap: valid
                                  ? () => Navigator.pop(context, i)
                                  : null);
                        })),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'))
                ]));
    scroll.dispose();
    if (!mounted ||
        index == null ||
        !identical(times, widget.times) ||
        delay != widget.delayMs) {
      return;
    }
    setState(() => _a = null);
    await _send(_current.withLoop(at(index), at(index + 1)));
  }

  Widget _adjust({required bool tempo}) {
    final p = _current;
    final value = tempo ? _tempo ?? p.tempoPercent : _pitch ?? p.semitones;
    final label = tempo ? 'Tempo' : 'Key';
    final formatted = tempo ? '$value%' : '${value > 0 ? '+' : ''}$value st';
    void change(int v) => _send(tempo ? p.withTempo(v) : p.withPitch(v));
    final palette = CrossAmpFeatureScope.of(context).palette;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
            child: Text('$label  $formatted',
                style: const TextStyle(fontWeight: FontWeight.w600))),
        IconButton(
            tooltip: 'Reset ${label.toLowerCase()}',
            color: palette.accent,
            onPressed: !_enabled || value == (tempo ? 100 : 0)
                ? null
                : () => change(tempo ? 100 : 0),
            icon: const Icon(Icons.restart_alt, size: 20)),
      ]),
      Semantics(
          label: label,
          child: Slider(
              key: ValueKey('practice-${label.toLowerCase()}'),
              activeColor: palette.accent,
              inactiveColor: palette.line,
              min: tempo ? 75 : -6,
              max: tempo ? 125 : 6,
              divisions: tempo ? 50 : 12,
              value: value.toDouble(),
              label: formatted,
              semanticFormatterCallback: (v) =>
                  tempo ? '${v.round()} percent' : '${v.round()} semitones',
              onChanged: !_enabled
                  ? null
                  : (v) => setState(() {
                        if (tempo) {
                          _tempo = v.round();
                        } else {
                          _pitch = v.round();
                        }
                      }),
              onChangeEnd: (v) {
                setState(() {
                  _tempo = _pitch = null;
                });
                change(v.round());
              })),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = _current;
    final palette = CrossAmpFeatureScope.of(context).palette;
    if (widget.state['available'] != true) {
      return Text('Play the selected local recording to practice.',
          style: TextStyle(color: palette.muted));
    }
    Widget action(String label, VoidCallback? tap) => TextButton(
        style: TextButton.styleFrom(
            foregroundColor: palette.accent,
            disabledForegroundColor: palette.muted),
        onPressed: _enabled ? tap : null,
        child: Text(label));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (p.looping)
        Text('A  ${_time(p.startMs)}   •   B  ${_time(p.endMs)}',
            style: TextStyle(color: palette.accent))
      else if (_a != null)
        Text('A  ${_time(_a!)}   •   Mark B to repeat')
      else
        Text('Mark a section or choose a timed line.',
            style: TextStyle(color: palette.muted)),
      Wrap(spacing: 4, children: [
        if (!p.looping) ...[
          action('Mark A', () => _mark(true)),
          action('Mark B', _a == null ? null : () => _mark(false)),
        ],
        if (widget.times.isNotEmpty) action('Repeat a line…', _chooseLine),
        if (p.looping || _a != null)
          action('Clear loop', () {
            setState(() => _a = null);
            if (p.looping) _send(p.withLoop(0, 0));
          }),
      ]),
      if (_error != null) Semantics(liveRegion: true, child: Text(_error!)),
      _adjust(tempo: true),
      _adjust(tempo: false),
      if (widget.state['settings'] != null) ...[
        Text(
            'Practice stays on this recording. Stop or switch tracks to reset.',
            style: TextStyle(color: palette.muted)),
        action('Reset practice', () {
          setState(() => _a = null);
          _send(const Practice());
        }),
      ]
    ]);
  }
}
