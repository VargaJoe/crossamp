// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'package:flutter/material.dart';
import 'feature_chrome.dart';
import '../services/player_controller.dart';
import '../services/player_session.dart';
import '../services/system_controls.dart';

class SystemControlsPage extends StatefulWidget {
  const SystemControlsPage({super.key, required this.session});
  final PlayerSession session;
  @override
  State<SystemControlsPage> createState() => _SystemControlsPageState();
}

class _SystemControlsPageState extends State<SystemControlsPage>
    with WidgetsBindingObserver {
  SystemControls get controls => widget.session.systemControls!;
  final _minutes = TextEditingController(text: '30');
  List<AudioOutput> _outputs = [];
  Map<String, dynamic> _androidOutputs = {};
  String? _error;
  bool _busy = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controls.addListener(_changed);
    _refresh();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (controls.platform == SystemPlatform.android) {
        unawaited(controls.refreshTimer().catchError((Object _) {}));
      } else {
        _changed();
      }
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      final error = widget.session.owner?.error ??
          widget.session.data['error'] as String?;
      if (error != null) {
        _error = error;
      }
    } catch (error) {
      if (mounted) _error = '$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() => _run(() async {
        if (controls.platform == SystemPlatform.android) {
          _androidOutputs = await controls.androidOutputs();
          await controls.refreshTimer();
        } else {
          _outputs = await widget.session.outputDevices();
        }
      });
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controls.removeListener(_changed);
    _ticker?.cancel();
    _minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final windows = controls.platform == SystemPlatform.windows;
    final deadline = controls.sleepDeadline;
    final seconds = deadline == null
        ? 0
        : deadline.difference(DateTime.now()).inSeconds.clamp(0, 86400);
    final selected = widget.session.owner?.outputDeviceId ??
        widget.session.data['outputDeviceId'] as String?;
    return CrossAmpPage(
      title: 'System controls',
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_error != null)
          Text(_error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (controls.message != null) Text(controls.message!),
        const Text('Audio output', style: TextStyle(fontSize: 20)),
        if (windows) ...[
          const Text(
              'Switches CrossAmp only. Finite tracks keep their position; live streams reconnect. Output selection lasts for this session.'),
          RadioListTile<String>(
              title: const Text('System default'),
              value: '',
              groupValue: selected ?? '',
              onChanged: _busy
                  ? null
                  : (_) => _run(() async {
                        await widget.session
                            .command('selectOutput', {'id': null});
                      })),
          for (final output in _outputs)
            RadioListTile<String>(
                title: Text(output.name),
                subtitle: output.isDefault
                    ? const Text('Current Windows default')
                    : null,
                value: output.id,
                groupValue: selected ?? '',
                onChanged: _busy
                    ? null
                    : (_) => _run(() async {
                          await widget.session
                              .command('selectOutput', {'id': output.id});
                        })),
          if (selected != null && !_outputs.any((o) => o.id == selected))
            const Text(
                'Selected output is unavailable. Choose another output to continue.'),
        ] else ...[
          Text(_androidOutputs['description'] as String? ??
              'Android manages media routing for this device.'),
          for (final raw in _androidOutputs['devices'] as List? ?? [])
            ListTile(
                dense: true,
                leading: const Icon(Icons.speaker),
                title: Text((raw as Map)['name'] as String? ?? 'Audio device'),
                subtitle: raw['selected'] == true
                    ? const Text('Current system route')
                    : null),
          FilledButton.tonal(
              onPressed: _busy || _androidOutputs['canChooseOutput'] != true
                  ? null
                  : () => _run(controls.chooseAndroidOutput),
              child: const Text('Choose output in Android')),
        ],
        TextButton.icon(
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh outputs')),
        const Divider(),
        const Text('Sleep timer', style: TextStyle(fontSize: 20)),
        Text(deadline == null
            ? 'Off'
            : 'Stops in ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'),
        const Text(
            'Stops playback, including radio. The timer ends when CrossAmp exits; it does not shut down the device.'),
        Wrap(spacing: 8, children: [
          for (final minutes in [15, 30, 60, 90])
            OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _run(() =>
                        controls.setSleepTimer(Duration(minutes: minutes))),
                child: Text('$minutes min'))
        ]),
        Row(children: [
          Expanded(
              child: TextField(
                  controller: _minutes,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'Minutes (1–1440)'))),
          const SizedBox(width: 8),
          FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        final value = int.tryParse(_minutes.text);
                        if (value == null || value < 1 || value > 1440) {
                          throw const FormatException(
                              'Enter 1 to 1440 minutes.');
                        }
                        await controls.setSleepTimer(Duration(minutes: value));
                      }),
              child: const Text('Set timer')),
        ]),
        TextButton(
            onPressed: _busy || deadline == null
                ? null
                : () => _run(controls.cancelSleepTimer),
            child: const Text('Cancel timer')),
        if (windows) ...[
          const Divider(),
          SwitchListTile(
              title: const Text('Global hotkeys and media keys'),
              value: controls.requestedHotkeys,
              subtitle: const Text(
                  'Ctrl+Alt+Space: play/pause · Ctrl+Alt+←/→: previous/next · Ctrl+Alt+S: stop'),
              onChanged: _busy || !controls.available
                  ? null
                  : (enabled) =>
                      _run(() => controls.configureHotkeys(enabled))),
          if (controls.hotkeyErrors.isNotEmpty)
            Text(
                'Unavailable shortcuts: ${controls.hotkeyErrors.join(', ')}. Another app may own these keys.'),
          FilledButton.tonal(
              onPressed: !controls.available
                  ? null
                  : () async {
                      if (Navigator.canPop(context)) {
                        Navigator.of(context).pop();
                      }
                      await widget.session.command('hideToTray');
                    },
              child: const Text('Hide to tray')),
          const Text(
              'Open CrossAmp from its tray icon. Closing the player still exits CrossAmp.'),
        ],
      ]),
    );
  }
}
