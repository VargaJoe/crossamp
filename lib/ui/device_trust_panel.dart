// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'package:flutter/material.dart';

import '../services/device_link_feature.dart';

class DeviceTrustPanel extends StatefulWidget {
  const DeviceTrustPanel({super.key, required this.feature});
  final DeviceLinkFeature feature;

  @override
  State<DeviceTrustPanel> createState() => _DeviceTrustPanelState();
}

class _DeviceTrustPanelState extends State<DeviceTrustPanel> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Device action failed. Check both devices and pair again if the network changed.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.feature;
    if (!link.canSave) return const SizedBox.shrink();
    final saved = link.savedDevices;
    final available =
        link.peers.where((p) => !saved.any((s) => s['peerId'] == p.id));
    if (!link.storageError &&
        saved.isEmpty &&
        available.isEmpty &&
        _error == null) {
      return const SizedBox.shrink();
    }
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Remembered devices',
                    style: Theme.of(context).textTheme.titleMedium),
                if (link.storageError) ...[
                  const Text(
                      'Saved devices could not be read or updated. Clear them before restarting to prevent old access from returning. This stops linking.'),
                  TextButton(
                      onPressed: _busy ? null : () => _run(link.clearTrust),
                      child: const Text('Stop and clear saved devices')),
                ] else ...[
                  const Text(
                      'Remember on both devices to reuse approved permissions when linking is enabled. Music sharing stays off after reconnecting.'),
                  if (link.outboundOnly)
                    const Text(
                        'For outgoing-only pairing, reconnect from this PC after enabling linking on both devices.'),
                  for (final p in available)
                    OutlinedButton.icon(
                        icon: const Icon(Icons.devices),
                        label: Text(
                            'Remember ${p.deviceName} · ${p.fingerprint.substring(0, 6)}'),
                        onPressed: _busy
                            ? null
                            : () => _run(() => link.remember(p.id))),
                  for (final d in saved) ...[
                    const Divider(),
                    Text(
                        "${d['name']} · ${d['host']} · ${d['peerId'] != null ? 'Connected' : d['busy'] == true ? 'Connecting…' : 'Offline'}"),
                    Text((d['grants'] as List).join(' · ')),
                    if (d['client'] == true)
                      SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                              'Reconnect automatically when linking is on'),
                          value: d['auto'] == true,
                          onChanged: _busy
                              ? null
                              : (v) => _run(
                                  () => link.setAuto(d['id'] as String, v)))
                    else if (d['peerId'] == null)
                      Text(link.outboundOnly
                          ? 'This pairing requires incoming connections. Allow them or pair again in outgoing-only mode.'
                          : "Reconnect from ${d['name']} after enabling linking on both devices."),
                    Wrap(spacing: 8, children: [
                      if (d['client'] == true && d['peerId'] == null)
                        OutlinedButton(
                            onPressed: _busy ||
                                    !link.isListening ||
                                    d['busy'] == true
                                ? null
                                : () => _run(
                                    () => link.reconnect(d['id'] as String)),
                            child: const Text('Reconnect')),
                      TextButton(
                          onPressed: _busy
                              ? null
                              : () =>
                                  _run(() => link.forget(d['id'] as String)),
                          child: Text(d['peerId'] == null
                              ? 'Forget'
                              : 'Disconnect and forget')),
                    ]),
                  ],
                ],
                if (_error != null)
                  Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ],
            )));
  }
}
