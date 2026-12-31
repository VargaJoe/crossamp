// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/device_link.dart';
import '../services/device_link_feature.dart';
import '../services/player_session.dart';
import 'device_pairing_panel.dart';
import 'device_trust_panel.dart';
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
  final _scroll = ScrollController();
  final _adapters = <String, String>{};
  final _permissions = DeviceLinkPermission.values.toSet();
  List<InternetAddress> _addresses = [];
  InternetAddress? _selected;
  String? _error;
  bool _busy = false;
  bool _allowIncoming = false;
  bool _wasConnecting = false;
  String? _pendingId;
  int _peerCount = 0;

  @override
  void initState() {
    super.initState();
    bridge.addListener(_changed);
    // Interface discovery must not disable controls on an existing session.
    unawaited(_networks().catchError((Object _) {
      if (mounted && !bridge.isListening) {
        setState(() => _error = 'Refresh networks to select a local address.');
      }
    }));
  }

  void _changed() {
    if (!mounted) return;
    final pending = bridge.pending.firstOrNull?.id;
    if ((pending != null && pending != _pendingId) ||
        (bridge.isConnecting && !_wasConnecting) ||
        bridge.peers.length > _peerCount) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    _pendingId = pending;
    _wasConnecting = bridge.isConnecting;
    if (bridge.isListening) _allowIncoming = false;
    _peerCount = bridge.peers.length;
    setState(() {});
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
        _error = bridge.linkMessage.contains('timed out') ||
                bridge.linkMessage.contains('reached')
            ? 'Check both network addresses. If the phone is waiting, enter its address and port below the QR code on the PC.'
            : 'Check both devices, sharing permissions and the selected tracks.';
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _networks() async {
    final networks =
        await NetworkInterface.list(type: InternetAddressType.IPv4);
    if (!mounted) return;
    _adapters.clear();
    for (final network in networks) {
      for (final address in network.addresses) {
        if (!address.isLoopback && DeviceLink.isAllowedAddress(address)) {
          _adapters[address.address] = network.name;
        }
      }
    }
    _addresses = _adapters.keys.map(InternetAddress.new).toList();
    // Avoid silently binding to a virtual or VPN adapter on multi-homed PCs.
    setState(() => _selected = _addresses.length == 1
        ? _addresses.single
        : _addresses.where((a) => a.address == _selected?.address).firstOrNull);
  }

  @override
  void dispose() {
    bridge.removeListener(_changed);
    if (widget.feature == null) bridge.dispose();
    _scroll.dispose();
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
          DeviceLinkPermission.share => 'Allow music sharing and approved sync',
        }),
        onChanged: _busy
            ? null
            : (v) => setState(() {
                  v == true ? _permissions.add(p) : _permissions.remove(p);
                }),
      );
  @override
  Widget build(BuildContext context) {
    return CrossAmpPage(
      title: 'Device link',
      body: SafeArea(
          child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.all(16),
              children: [
            if (bridge.message != null) Text(bridge.message!),
            if (bridge.sending && bridge.totalBytes > 0)
              Text(
                  'Sent ${bridge.sentBytes} bytes · ${bridge.totalBytes} bytes selected'),
            if (bridge.connectionError != null) Text(bridge.connectionError!),
            if (_error != null)
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            Semantics(liveRegion: true, child: Text(bridge.linkMessage)),
            for (final request in bridge.pending)
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                'Approve ${request.deviceName} (${request.remoteAddress.address})?'),
                            Text(request.localController
                                ? 'You control playback on the other device.'
                                : 'The other device controls playback here.'),
                            const Text(
                                'Choose which requested permissions to allow. Compare fingerprints on both devices after approval.'),
                            for (final p in request.requestedPermissions)
                              _permission(p),
                            Wrap(spacing: 8, children: [
                              FilledButton(
                                  onPressed: _busy ||
                                          request.requestedPermissions
                                              .intersection(_permissions)
                                              .isEmpty
                                      ? null
                                      : () => _run(() async {
                                            await bridge.approve(request.id,
                                                permissions: request
                                                    .requestedPermissions
                                                    .intersection(
                                                        _permissions));
                                          }),
                                  child: const Text('Approve device')),
                              TextButton(
                                  onPressed: () =>
                                      _urgent(() => bridge.deny(request.id)),
                                  child: const Text('Deny')),
                            ]),
                          ]))),
            for (final offer in bridge.offers.reversed
                .where((o) => !['done', 'cancelled'].contains(o.state)))
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                '${offer.peer.deviceName}: ${offer.handoff ? 'Playback handoff' : offer.sync ? 'Offline sync' : 'Append queue'} · ${trackCountLabel(offer.entries.length)}'),
                            Text(
                                '${offer.state} · ${offer.bytes} bytes received'),
                            if (offer.state == 'approval') ...[
                              Text(offer.entries
                                  .take(5)
                                  .map((e) => e['title'])
                                  .join('\n')),
                              Text(offer.handoff
                                  ? 'Accepting replaces this queue when the source pauses. Live/unknown-duration streams reconnect without a seek.'
                                  : offer.sync
                                      ? 'Keep verified copies offline and append new tracks without starting playback.'
                                      : 'Accepting appends files without changing current playback.'),
                              FilledButton(
                                  onPressed: () =>
                                      _run(() => bridge.accept(offer)),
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
            DeviceTrustPanel(feature: bridge),
            const SizedBox(height: 8),
            if (!bridge.isListening) ...[
              Text('Choose this device’s network',
                  style: Theme.of(context).textTheme.titleMedium),
              const Text(
                  'Enable linking on both devices using the same private Wi-Fi or Ethernet network.'),
              if (_addresses.isEmpty)
                const Text(
                    'No private IPv4 address found. Connect to the network and refresh.'),
              if (_addresses.length > 1)
                const Text(
                    'Choose the adapter connected to the other device’s network. Check for virtual or VPN adapters.'),
              const SizedBox(height: 12),
              DropdownButtonFormField<InternetAddress>(
                  isExpanded: true,
                  value: _selected,
                  decoration:
                      const InputDecoration(labelText: 'Local network address'),
                  items: [
                    for (final a in _addresses)
                      DropdownMenuItem(
                          value: a,
                          child: Text('${a.address} · ${_adapters[a.address]}',
                              overflow: TextOverflow.ellipsis))
                  ],
                  onChanged:
                      _busy ? null : (a) => setState(() => _selected = a)),
              if (defaultTargetPlatform == TargetPlatform.windows)
                ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Advanced network settings'),
                    subtitle: Text(_allowIncoming
                        ? 'Incoming connections allowed for this session'
                        : 'Outgoing only · Recommended for Android'),
                    children: [
                      SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Allow incoming connections'),
                          subtitle: const Text(
                              'Leave this off for Android. To link two PCs, enable it on one PC, create an invitation there and paste it on the other. Windows Firewall may ask for permission.'),
                          value: _allowIncoming,
                          onChanged: _busy
                              ? null
                              : (value) =>
                                  setState(() => _allowIncoming = value)),
                    ]),
              Wrap(spacing: 8, children: [
                FilledButton(
                    onPressed: _busy || _selected == null
                        ? null
                        : () => _run(() => bridge.start(_selected!,
                            outboundOnly: _allowIncoming ? false : null)),
                    child: const Text('Enable on this network')),
                TextButton(
                    onPressed: _busy ? null : () => _run(_networks),
                    child: const Text('Refresh networks')),
              ]),
            ] else ...[
              Text(bridge.outboundOnly
                  ? 'Enabled on ${bridge.listeningAddress!.address} · Outgoing only · Keep both apps open during transfers.'
                  : 'Enabled on ${bridge.listeningAddress!.address}:${bridge.listeningPort} · Keep both apps open during transfers.'),
              TextButton(
                  onPressed: () => _urgent(bridge.close),
                  child: const Text('Turn off and disconnect all devices')),
              if (bridge.savedDevices.isNotEmpty)
                const Text(
                    'Remembered devices stay saved until you forget them.'),
              const Divider(),
              if (bridge.isConnecting)
                TextButton(
                    onPressed: () => _urgent(bridge.cancelConnect),
                    child: const Text('Cancel pairing'))
              else if (bridge.pending.isEmpty)
                DevicePairingPanel(
                    feature: bridge,
                    busy: _busy,
                    run: _run,
                    permissions: _permissions,
                    permission: _permission),
            ],
          ])),
    );
  }

  Widget _peer(DeviceLinkFeaturePeer peer) {
    final active = bridge.controllerTarget == peer.id;
    final control = peer.permissions.contains(DeviceLinkPermission.control);
    final share = peer.permissions.contains(DeviceLinkPermission.share);
    final transfers =
        share && peer.permissions.contains(DeviceLinkPermission.receive);
    return Card(
      key: ValueKey(peer.id),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(peer.deviceName, style: Theme.of(context).textTheme.titleLarge),
          Text(peer.localController
              ? 'This device is the controller'
              : 'This device is the player'),
          SelectableText('Session fingerprint: ${peer.fingerprint}'),
          if (peer.localController && control) ...[
            const SizedBox(height: 8),
            FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                          if (active) {
                            await bridge.local();
                          } else {
                            await bridge.remote(peer);
                            if (mounted && widget.session != null) {
                              Navigator.maybePop(context);
                            }
                          }
                        }),
                icon:
                    Icon(active ? Icons.home_outlined : Icons.settings_remote),
                label: Text(active
                    ? 'Return to local player'
                    : 'Control from main player')),
            Text(active
                ? 'Use the main player, playlist and EQ. Choose Return to local player in the player menu to exit.'
                : 'Local playback pauses when you start controlling this player.'),
            _QueueEditor(peer: peer, bridge: bridge, share: share),
          ],
          if (share && !peer.localController)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Share music for this session'),
                subtitle: const Text(
                    'Allow this controller to browse and read audio from this queue and library.'),
                value: peer.sharing,
                onChanged: (v) => _urgent(() => bridge.shareMusic(peer, v))),
          if (share && peer.localController) ...[
            const Divider(),
            const Text('Listen here',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const Text(
                'Enable Share music on the player first. Keep both apps connected.'),
            if (control)
              OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                        title: const Text('Continue here?'),
                                        content: const Text(
                                            'Pause the other player and replace this queue with its current local track. Streaming requires the other player to stay online.'),
                                        actions: [
                                          TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context, false),
                                              child: const Text('Cancel')),
                                          FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(context, true),
                                              child:
                                                  const Text('Continue here')),
                                        ]));
                            if (confirmed == true && mounted) {
                              await bridge.listen(peer);
                            }
                          }),
                  child: const Text('Continue current track here')),
            _MusicBrowser(peer: peer, bridge: bridge, control: control),
          ],
          if (transfers && !peer.localController) ...[
            const Divider(),
            const Text('Prepare for offline listening',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const Text(
                'Sync local files in advance. The receiver approves each request. Existing verified files are reused.'),
            Wrap(spacing: 8, children: [
              for (final current in [true, false])
                OutlinedButton(
                    onPressed: _busy ||
                            bridge.sending ||
                            (current
                                ? bridge.currentIndex < 0
                                : bridge.queueLength == 0)
                        ? null
                        : () => _run(() =>
                            bridge.send(peer, current: current, sync: true)),
                    child: Text(current ? 'Sync track' : 'Sync queue')),
            ]),
            const Text('Hand off playback',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const Text(
                'Use prepared files or the original stream URLs. Missing files must be synced first.'),
            Wrap(spacing: 8, children: [
              for (final current in [true, false])
                FilledButton(
                    onPressed:
                        _busy || bridge.sending || bridge.currentIndex < 0
                            ? null
                            : () => _run(() => bridge.send(peer,
                                current: current, prepared: true)),
                    child: Text(current ? 'Hand off track' : 'Hand off queue')),
            ]),
          ],
          TextButton(
              onPressed: () => _urgent(() => bridge.revoke(peer.id)),
              child: const Text('Revoke device')),
        ]),
      ),
    );
  }
}

class _QueueEditor extends StatefulWidget {
  const _QueueEditor(
      {required this.peer, required this.bridge, required this.share});
  final DeviceLinkFeaturePeer peer;
  final DeviceLinkFeature bridge;
  final bool share;

  @override
  State<_QueueEditor> createState() => _QueueEditorState();
}

class _QueueEditorState extends State<_QueueEditor> {
  Map<String, dynamic>? page;
  bool busy = false;
  String? notice;

  Future<void> load(int offset, {Future<void> Function()? edit}) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      await edit?.call();
    } catch (_) {
      notice = 'Edit not confirmed. Check the refreshed queue.';
    }
    if (!mounted) return;
    try {
      page = await widget.bridge.queuePage(widget.peer, offset);
    } catch (_) {
      page = null;
      notice = 'Queue unavailable. Check the player and refresh.';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final offset = page?['offset'] as int? ?? 0;
    final total = page?['total'] as int? ?? 0;
    final items = page?['items'] as List? ?? const [];
    final revision = page?['revision'] as String?;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Edit remote queue'),
      onExpansionChanged: (open) {
        if (open) load(offset);
      },
      children: [
        if (widget.share)
          const Text(
              'To add tracks, open Browse shared music and choose Add to remote queue.'),
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Text(notice!),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          IconButton(
              tooltip: 'Refresh remote queue',
              onPressed: busy ? null : () => load(offset),
              icon: const Icon(Icons.refresh)),
          if (items.isNotEmpty) ...[
            IconButton(
                tooltip: 'Previous queue page',
                onPressed: busy || offset == 0 ? null : () => load(offset - 40),
                icon: const Icon(Icons.chevron_left)),
            Text('${offset + 1}–${offset + items.length} of $total'),
            IconButton(
                tooltip: 'Next queue page',
                onPressed: busy || offset + items.length >= total
                    ? null
                    : () => load(offset + items.length),
                icon: const Icon(Icons.chevron_right)),
          ] else if (page != null && !busy)
            const Text('Remote queue is empty.'),
        ]),
        for (var i = 0; i < items.length; ++i)
          ListTile(
            contentPadding: EdgeInsets.zero,
            selected: page?['current'] == offset + i,
            title: Text(
                '${offset + i + 1}. ${items[i]['title'] == '' ? 'Untitled' : items[i]['title']}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
            subtitle: items[i]['artist'] == ''
                ? null
                : Text(items[i]['artist'],
                    maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: PopupMenuButton<int>(
              enabled: !busy,
              tooltip: 'Edit queue item ${offset + i + 1}',
              onSelected: (to) => load(to < 0 ? offset : to,
                  edit: () => widget.bridge.editQueue(
                      widget.peer, revision!, offset + i,
                      to: to < 0 ? null : to)),
              itemBuilder: (_) => [
                if (offset + i > 0)
                  PopupMenuItem(
                      value: offset + i - 1, child: const Text('Move up')),
                if (offset + i + 1 < total)
                  PopupMenuItem(
                      value: offset + i + 1, child: const Text('Move down')),
                if (offset + i > 1)
                  const PopupMenuItem(value: 0, child: Text('Move to top')),
                if (offset + i + 2 < total)
                  PopupMenuItem(
                      value: total - 1, child: const Text('Move to end')),
                const PopupMenuItem(
                    value: -1, child: Text('Remove from queue')),
              ],
            ),
          ),
      ],
    );
  }
}

class _MusicBrowser extends StatefulWidget {
  const _MusicBrowser(
      {required this.peer, required this.bridge, required this.control});
  final DeviceLinkFeaturePeer peer;
  final DeviceLinkFeature bridge;
  final bool control;
  @override
  State<_MusicBrowser> createState() => _MusicBrowserState();
}

class _MusicBrowserState extends State<_MusicBrowser> {
  final query = TextEditingController();
  final selected = <String>{};
  List items = const [];
  String source = 'queue';
  int offset = 0, total = 0;
  bool busy = false;
  String? notice;

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      await work();
    } catch (_) {
      notice = 'Check music sharing on the player and try again.';
    }
    if (mounted) {
      setState(() {
        busy = false;
      });
    }
  }

  Future<void> load(int start) => run(() async {
        final result = await widget.bridge
            .browse(widget.peer, source, query.text.trim(), start);
        items = result['items'] as List;
        offset = start;
        total = result['total'] as int;
        if (items.isEmpty) notice = 'No local tracks found.';
      });

  @override
  Widget build(BuildContext context) => ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Browse shared music'),
          onExpansionChanged: (open) {
            if (open && items.isEmpty) load(0);
          },
          children: [
            Wrap(spacing: 8, children: [
              for (final name in ['queue', 'library'])
                ChoiceChip(
                    label: Text(name == 'queue' ? 'Queue' : 'Library'),
                    selected: source == name,
                    onSelected: busy
                        ? null
                        : (_) {
                            source = name;
                            selected.clear();
                            items = const [];
                            offset = total = 0;
                            load(0);
                          }),
            ]),
            TextField(
                controller: query,
                maxLength: 256,
                enabled: !busy,
                onSubmitted: (_) => load(0),
                decoration: InputDecoration(
                    labelText: 'Title, artist or album',
                    counterText: '',
                    suffixIcon: IconButton(
                        tooltip: 'Search',
                        onPressed: busy ? null : () => load(0),
                        icon: const Icon(Icons.search)))),
            if (busy) const LinearProgressIndicator(),
            if (notice != null) Text(notice!),
            if (items.isNotEmpty || selected.isNotEmpty) ...[
              const Text(
                  'Stream up to 100 tracks in selection order. This replaces previous device streams and keeps local tracks.'),
              Wrap(spacing: 8, children: [
                OutlinedButton(
                    onPressed: busy || items.isEmpty || selected.length == 100
                        ? null
                        : () => setState(() {
                              for (final item in items) {
                                if (selected.length == 100) break;
                                selected.add(item['id'] as String);
                              }
                            }),
                    child: const Text('Select page')),
                if (selected.isNotEmpty) ...[
                  TextButton(
                      onPressed: busy ? null : () => setState(selected.clear),
                      child: const Text('Clear selection')),
                  FilledButton(
                      onPressed: busy
                          ? null
                          : () => run(() async {
                                await widget.bridge.listenSelection(
                                    widget.peer, selected.toList());
                                notice =
                                    'Streaming ${selected.length} tracks on this device.';
                                selected.clear();
                              }),
                      child: Text('Stream here (${selected.length})')),
                ],
              ]),
            ],
            if (items.isNotEmpty)
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                IconButton(
                    tooltip: 'Previous page',
                    onPressed:
                        busy || offset == 0 ? null : () => load(offset - 40),
                    icon: const Icon(Icons.chevron_left)),
                Text('${offset + 1}–${offset + items.length} of $total'),
                IconButton(
                    tooltip: 'Next page',
                    onPressed: busy || offset + items.length >= total
                        ? null
                        : () => load(offset + 40),
                    icon: const Icon(Icons.chevron_right)),
              ]),
            for (final item in items)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Checkbox(
                      value: selected.contains(item['id']),
                      semanticLabel: 'Select ${item['title']}',
                      onChanged: busy ||
                              selected.length == 100 &&
                                  !selected.contains(item['id'])
                          ? null
                          : (checked) => setState(() {
                                if (checked == true) {
                                  selected.add(item['id'] as String);
                                } else {
                                  selected.remove(item['id']);
                                }
                              })),
                  title: Text(item['title'],
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      [item['artist'], item['album']]
                          .where((s) => s != '')
                          .join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  trailing: PopupMenuButton<String>(
                      enabled: !busy,
                      tooltip: 'Track actions',
                      onSelected: (action) => run(() async {
                            if (action == 'listen') {
                              await widget.bridge
                                  .listen(widget.peer, id: item['id']);
                              notice = 'Streaming on this device.';
                            } else {
                              await widget.bridge
                                  .enqueue(widget.peer, item['id']);
                              notice = 'Added to the other player.';
                            }
                          }),
                      itemBuilder: (_) => [
                            const PopupMenuItem(
                                value: 'listen', child: Text('Stream here')),
                            if (widget.control)
                              const PopupMenuItem(
                                  value: 'enqueue',
                                  child: Text('Add to remote queue')),
                          ])),
          ]);
}
