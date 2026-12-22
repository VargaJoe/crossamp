// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/device_link.dart';
import '../services/device_link_feature.dart';
import '../services/player_session.dart';
import 'feature_chrome.dart';
import 'track_count.dart';

class DeviceLinkPage extends StatefulWidget {
  const DeviceLinkPage({super.key, this.session, this.feature})
      : assert(session != null || feature != null);
  final PlayerSession? session;
  final DeviceLinkFeature? feature;
  @override
  State<DeviceLinkPage> createState() => _DeviceLinkPageState();
}

class _DeviceLinkPageState extends State<DeviceLinkPage> {
  late final DeviceLinkFeature bridge = widget.feature ??
      DeviceLinkFeature.local(widget.session!.ensureDeviceLink());
  final _code = TextEditingController();
  final _permissions = DeviceLinkPermission.values.toSet();
  List<InternetAddress> _addresses = [];
  InternetAddress? _selected;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    bridge.addListener(_changed);
    _run(_networks);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _urgent(Future<void> Function() action) {
    unawaited(action().catchError((Object _) {
      if (mounted) {
        setState(() => _error = 'Could not close the device connection.');
      }
    }));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        _error =
            'The action could not complete. Check both devices and their permissions.';
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _networks() async {
    final networks =
        await NetworkInterface.list(type: InternetAddressType.IPv4);
    if (!mounted) return;
    _addresses = networks
        .expand((n) => n.addresses)
        .where(DeviceLink.isAllowedAddress)
        .toList();
    _selected = _addresses.firstOrNull;
  }

  Future<void> _control(DeviceLinkFeaturePeer peer, String op,
          [Map<String, dynamic> args = const {}]) =>
      _run(() => bridge.control(peer, op, args));

  @override
  void dispose() {
    bridge.removeListener(_changed);
    if (widget.feature == null) bridge.dispose();
    _code.dispose();
    super.dispose();
  }

  Widget _permission(DeviceLinkPermission p) => CheckboxListTile(
        dense: true,
        value: _permissions.contains(p),
        title: Text(switch (p) {
          DeviceLinkPermission.control =>
            'Remote playback control and queue details',
          DeviceLinkPermission.receive =>
            'Receive queues and playback handoffs (ask each time)',
          DeviceLinkPermission.share => 'Read explicitly sent audio files',
        }),
        onChanged: _busy
            ? null
            : (v) => setState(() {
                  v == true ? _permissions.add(p) : _permissions.remove(p);
                }),
      );
  @override
  Widget build(BuildContext context) {
    final invitation = bridge.invitation;
    return CrossAmpPage(
      title: 'Device link',
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        const Text(
            'Pair CrossAmp on your Windows PC and Android device on the same private IPv4 network. No account or cloud service.'),
        const SizedBox(height: 8),
        const Text(
            'Off by default. Pairings last until either app closes or linking is turned off. Keep both apps open during transfer; Android may suspend an idle background app.'),
        const SizedBox(height: 12),
        if (!bridge.isListening) ...[
          DropdownButtonFormField<InternetAddress>(
              isExpanded: true,
              value: _selected,
              decoration:
                  const InputDecoration(labelText: 'Local network address'),
              items: [
                for (final a in _addresses)
                  DropdownMenuItem(value: a, child: Text(a.address))
              ],
              onChanged: _busy ? null : (a) => setState(() => _selected = a)),
          Wrap(spacing: 8, children: [
            FilledButton(
                onPressed: _busy || _selected == null
                    ? null
                    : () => _run(() => bridge.start(_selected!)),
                child: const Text('Enable on this network')),
            TextButton(
                onPressed: _busy ? null : () => _run(_networks),
                child: const Text('Refresh networks')),
          ]),
        ] else ...[
          Text(
              'Enabled on ${bridge.listeningAddress!.address}:${bridge.listeningPort}'),
          TextButton(
              onPressed: () => _urgent(bridge.close),
              child: const Text('Turn off and revoke all devices')),
          const Divider(),
          const Text(
              '1. Create an invitation on one device and paste it into the other. 2. Approve the named device on the host. Compare the session fingerprint on both devices.'),
          FilledButton(
              onPressed: _busy || bridge.isConnecting
                  ? null
                  : () => _run(bridge.createInvitation),
              child: const Text('Create invitation (2 minutes)')),
          if (invitation != null) ...[
            Text(
                'Expires at ${invitation.expiresAt.toLocal().toString().substring(11, 19)}. Share privately; it contains a pairing secret.'),
            SelectableText(invitation.code, maxLines: 5),
            TextButton.icon(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: invitation.code)),
                icon: const Icon(Icons.copy),
                label: const Text('Copy invitation')),
          ],
          TextField(
              controller: _code,
              minLines: 1,
              maxLines: 4,
              autocorrect: false,
              decoration: const InputDecoration(
                  labelText: 'Invitation from the other device')),
          for (final p in DeviceLinkPermission.values) _permission(p),
          Wrap(spacing: 8, children: [
            FilledButton(
                onPressed: _busy || _permissions.isEmpty
                    ? null
                    : () => _run(() async {
                          final code = _code.text.trim();
                          _code.clear();
                          await bridge.connect(code,
                              permissions: Set.of(_permissions));
                        }),
                child: const Text('Connect and wait for approval')),
            if (bridge.isConnecting)
              TextButton(
                  onPressed: () => _urgent(bridge.cancelConnect),
                  child: const Text('Cancel pairing')),
          ]),
        ],
        Text(bridge.linkMessage),
        if (bridge.message != null) Text(bridge.message!),
        if (bridge.connectionError != null) Text(bridge.connectionError!),
        if (_error != null)
          Text(_error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        for (final request in bridge.pending)
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            'Approve ${request.deviceName} (${request.remoteAddress.address})?'),
                        Text(
                            'Requested in both directions: ${request.requestedPermissions.map((p) => p.name).join(', ')}'),
                        const Text(
                            'Use the checkboxes above to restrict permissions before approving.'),
                        Wrap(spacing: 8, children: [
                          FilledButton(
                              onPressed: () => _run(() async {
                                    await bridge.approve(request.id,
                                        permissions: request
                                            .requestedPermissions
                                            .intersection(_permissions));
                                  }),
                              child: const Text('Approve device')),
                          TextButton(
                              onPressed: () =>
                                  _urgent(() => bridge.deny(request.id)),
                              child: const Text('Deny')),
                        ]),
                      ]))),
        for (final offer in bridge.offers)
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            '${offer.peer.deviceName}: ${offer.handoff ? 'Playback handoff' : 'Append queue'} · ${trackCountLabel(offer.entries.length)}'),
                        Text('${offer.state} · ${offer.bytes} bytes received'),
                        if (offer.state == 'approval') ...[
                          Text(offer.entries
                              .take(5)
                              .map((e) => e['title'])
                              .join('\n')),
                          Text(offer.handoff
                              ? 'Accepting replaces this queue when the source pauses. Live/unknown-duration streams reconnect without a seek.'
                              : 'Accepting appends files without changing current playback.'),
                          FilledButton(
                              onPressed: () => _run(() => bridge.accept(offer)),
                              child: const Text('Accept transfer')),
                        ],
                        if (['approval', 'preparing', 'receiving', 'ready']
                            .contains(offer.state))
                          TextButton(
                              onPressed: () =>
                                  _urgent(() => bridge.reject(offer)),
                              child: const Text('Decline / cancel')),
                      ]))),
        for (final peer in bridge.peers) _peer(peer),
      ])),
    );
  }

  Widget _peer(DeviceLinkFeaturePeer peer) {
    final state = bridge.remoteState(peer.id);
    final queue = state?['queue'] as List? ?? [];
    final control = peer.permissions.contains(DeviceLinkPermission.control);
    final transfer = peer.permissions.contains(DeviceLinkPermission.receive) &&
        peer.permissions.contains(DeviceLinkPermission.share);
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(peer.deviceName,
                  style: Theme.of(context).textTheme.titleMedium),
              SelectableText('Session fingerprint: ${peer.fingerprint}'),
              Text(
                  'Allowed in both directions: ${peer.permissions.map((p) => p.name).join(', ')}'),
              TextButton(
                  onPressed: () => _urgent(() => bridge.revoke(peer.id)),
                  child: const Text('Revoke device')),
              if (control) ...[
                Text(state == null
                    ? 'Remote state unavailable. Keep the other app open.'
                    : '${state['status']} · ${state['positionMs']} / ${state['durationMs']} ms'),
                Wrap(spacing: 4, children: [
                  for (final op in ['previous', 'playPause', 'stop', 'next'])
                    TextButton(
                        onPressed: _busy ? null : () => _control(peer, op),
                        child: Text(op)),
                ]),
                if (state != null)
                  Slider(
                      value: ((state['volume'] as num?)?.toDouble() ?? 0)
                          .clamp(0, 1),
                      label: 'Remote volume',
                      onChanged: _busy
                          ? null
                          : (v) => _control(peer, 'volume', {'value': v})),
                if (state != null && (state['durationMs'] as num? ?? 0) > 0)
                  Slider(
                      value: ((state['positionMs'] as num?)?.toDouble() ?? 0)
                          .clamp(0, (state['durationMs'] as num).toDouble()),
                      max: (state['durationMs'] as num).toDouble(),
                      label: 'Remote position',
                      onChanged: _busy
                          ? null
                          : (v) => _control(peer, 'seek', {'ms': v.round()})),
                for (var i = 0; i < queue.length; i++)
                  ListTile(
                      dense: true,
                      selected: state?['index'] == i,
                      title: Text((queue[i] as Map)['title'] as String? ?? ''),
                      onTap: _busy
                          ? null
                          : () => _control(peer, 'jumpTo',
                              {'queueId': (queue[i] as Map)['queueId']})),
              ],
              if (transfer)
                Wrap(spacing: 8, children: [
                  TextButton(
                      onPressed: bridge.sending
                          ? null
                          : () => _run(() => bridge.send(peer)),
                      child: const Text('Send queue')),
                  TextButton(
                      onPressed: bridge.sending || bridge.currentIndex < 0
                          ? null
                          : () => _run(() => bridge.send(peer, current: true)),
                      child: const Text('Send current track')),
                  FilledButton(
                      onPressed: bridge.sending
                          ? null
                          : () => _run(() => bridge.send(peer, handoff: true)),
                      child: const Text('Hand off playback')),
                ]),
            ])));
  }
}
