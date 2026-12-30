// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../services/device_discovery.dart';
import '../services/device_link.dart';
import '../services/device_link_feature.dart';

class DevicePairingPanel extends StatefulWidget {
  const DevicePairingPanel(
      {super.key,
      required this.feature,
      required this.busy,
      required this.run,
      required this.permissions,
      required this.permission});
  final DeviceLinkFeature feature;
  final bool busy;
  final Future<void> Function(Future<void> Function()) run;
  final Set<DeviceLinkPermission> permissions;
  final Widget Function(DeviceLinkPermission) permission;

  @override
  State<DevicePairingPanel> createState() => _DevicePairingPanelState();
}

class _DevicePairingPanelState extends State<DevicePairingPanel>
    with WidgetsBindingObserver {
  final _code = TextEditingController();
  bool _join = defaultTargetPlatform == TargetPlatform.android;
  bool _controller = defaultTargetPlatform == TargetPlatform.android;
  bool _reveal = false;
  bool _scanning = false;
  final _found = <String, NearbyInvitation>{};
  DeviceDiscovery? _discovery;
  NearbyInvitation? _selected;
  String? _notice;
  String? _shown;
  QrImage? _qr;
  DeviceLinkFeature get bridge => widget.feature;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (bridge.invitation != null) _join = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      setState(_stop);
    }
  }

  @override
  void dispose() {
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    _code.dispose();
    super.dispose();
  }

  void _stop() {
    _discovery?.close();
    _discovery = null;
  }

  void _reset() {
    _stop();
    _selected = null;
    _reveal = false;
    _code.clear();
    _found.clear();
    _notice = null;
  }

  void _discover([NearbyInvitation? invite]) {
    if (_discovery != null) {
      setState(_stop);
      return;
    }
    final discovery = DeviceDiscovery();
    setState(() {
      _found.clear();
      _notice = null;
      _discovery = discovery;
    });
    unawaited(discovery.start(bridge.listeningAddress!, announce: invite,
        found: (entry) {
      if (_found.length < 16 && !_found.containsKey(entry.label)) {
        setState(() => _found[entry.label] = entry);
      }
    }, finished: (failed) {
      if (!mounted || discovery != _discovery) return;
      setState(() {
        _discovery = null;
        if (failed || (invite == null && _found.isEmpty)) {
          _notice = failed
              ? 'Discovery is unavailable here. Use the QR code or full invitation.'
              : 'No invitations found. Turn on Show nearby on the other device or use a full invitation.';
        }
      });
    }));
  }

  Future<void> _scan() async {
    setState(() {
      _stop();
      _notice = null;
      _scanning = true;
    });
    try {
      final code = await const MethodChannel('crossamp/android')
          .invokeMethod<String>('scanInvitation');
      if (!mounted || code == null) return;
      final (target, _) = NearbyInvitation.read(code);
      _reset();
      _code.text = code;
      _notice =
          'Scanned ${target.label}. Review your role and permissions before connecting.';
    } on FormatException {
      _notice = 'Scan a current CrossAmp invitation from the other device.';
    } catch (_) {
      _notice = 'Allow camera access to scan, or paste the invitation below.';
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _connect() async {
    final String code;
    try {
      final text = _code.text.trim();
      code = _selected?.complete(text.replaceAll(RegExp(r'\s'), '')) ?? text;
      final (target, _) = NearbyInvitation.read(code);
      if (target.address.address == bridge.listeningAddress?.address &&
          target.port == bridge.listeningPort) {
        setState(() => _notice = 'Use the invitation from the other device.');
        return;
      }
      if (target.outboundOnly && bridge.outboundOnly) {
        setState(() => _notice =
            'Both PCs are outgoing only. Turn off linking on one PC, allow incoming connections in Advanced network settings, and create a fresh invitation there.');
        return;
      }
    } on FormatException {
      setState(() => _notice = _selected == null
          ? 'Paste a complete, unexpired CrossAmp invitation.'
          : 'Check the 43-character key and invitation expiry.');
      return;
    }
    final permissions = Set.of(widget.permissions);
    setState(_reset);
    await widget.run(() => bridge.connect(code,
        permissions: permissions, asController: _controller));
  }

  @override
  Widget build(BuildContext context) {
    final invitation = bridge.invitation;
    if (_shown != invitation?.code) {
      if (!_join) _stop();
      _shown = invitation?.code;
      _qr = null;
    }
    final disabled = widget.busy || _scanning;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Pair a device', style: Theme.of(context).textTheme.titleMedium),
      Text(bridge.outboundOnly
          ? 'Use the same CrossAmp version on both devices. Invite your Android phone here, or join with an invitation from a device that allows incoming connections.'
          : 'Create an invitation on one device and join on the other. Either device can play the music.'),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        for (final join in [false, true])
          ChoiceChip(
            label: Text(join ? 'Join' : 'Invite'),
            avatar: Icon(join ? Icons.login : Icons.qr_code, size: 18),
            selected: _join == join,
            onSelected: disabled || _join == join
                ? null
                : (_) => setState(() {
                      _reset();
                      _join = join;
                    }),
          ),
      ]),
      const SizedBox(height: 8),
      if (_join) ..._joining(disabled) else ..._inviting(invitation, disabled),
      if (_notice != null) Semantics(liveRegion: true, child: Text(_notice!)),
    ]);
  }

  List<Widget> _inviting(
      DeviceLinkFeatureInvitation? invitation, bool disabled) {
    final create = OutlinedButton(
      onPressed: disabled
          ? null
          : () {
              setState(_reset);
              widget.run(bridge.createInvitation);
            },
      child: Text(invitation == null
          ? 'Create invitation (2 minutes)'
          : 'Replace invitation'),
    );
    if (invitation == null || !invitation.expiresAt.isAfter(DateTime.now())) {
      return [create];
    }
    final code = invitation.code;
    final NearbyInvitation target;
    final String key;
    try {
      (target, key) = NearbyInvitation.read(code);
    } on FormatException {
      return [
        const Text(
            'Choose a private LAN address and create a fresh invitation.'),
        create
      ];
    }
    _qr ??= QrImage(
        QrCode.fromData(data: code, errorCorrectLevel: QrErrorCorrectLevel.M));
    return [
      Text(target.outboundOnly
          ? 'On Android, choose Join → Scan invitation, then Connect and wait for approval. This PC connects automatically. Check the device and permissions before approving here.'
          : 'On Android, choose Join → Scan invitation. Approve here after checking the device and permissions.'),
      const SizedBox(height: 8),
      Center(
          child: Semantics(
              container: true,
              label: 'Private pairing QR code',
              child: CustomPaint(
                  size: const Size.square(292), painter: _QrPainter(_qr!)))),
      Text(
          'Private invitation · expires at ${invitation.expiresAt.toLocal().toString().substring(11, 19)}'),
      if (target.outboundOnly)
        _PhoneFallback(
            key: ValueKey(invitation.expiresAt),
            feature: bridge,
            disabled: disabled),
      Wrap(spacing: 8, children: [
        TextButton.icon(
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: code));
                if (mounted) {
                  setState(
                      () => _notice = 'Invitation copied. Share it privately.');
                }
              } catch (_) {
                if (mounted) {
                  setState(() => _notice = 'Could not copy. Try the QR code.');
                }
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy invitation')),
        create,
      ]),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _discovery != null,
        title: const Text('Show nearby'),
        subtitle: Text(target.outboundOnly
            ? 'Announce this invitation’s ID, address and expiry on this LAN. The key stays private.'
            : 'Announce this invitation’s ID, address, port and expiry on this LAN. The key stays private.'),
        onChanged: disabled ? null : (_) => _discover(target),
      ),
      if (_discovery != null) ...[
        Text(
            'Choose ${target.label} on the other device. Enter this private key there.'),
        SelectableText(key.replaceAllMapped(RegExp('.{4}'), (m) => '${m[0]} '),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 18)),
      ],
    ];
  }

  List<Widget> _joining(bool disabled) {
    final invite = _selected;
    return [
      Wrap(spacing: 8, children: [
        if (defaultTargetPlatform == TargetPlatform.android)
          FilledButton.icon(
              onPressed: disabled ? null : _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan invitation')),
        if (invite == null && !bridge.outboundOnly)
          OutlinedButton.icon(
              onPressed: disabled ? null : () => _discover(),
              icon: const Icon(Icons.radar),
              label: Text(_discovery == null ? 'Find nearby' : 'Stop search')),
      ]),
      if (invite == null) ...[
        if (_discovery != null)
          const Text(
              'Searching for 12 seconds. Turn on Show nearby on the inviting device.'),
        for (final target in _found.values.where((t) => !t.expired))
          TextButton(
              onPressed: disabled
                  ? null
                  : () => setState(() {
                        _reset();
                        _selected = target;
                      }),
              child: Text(target.label)),
      ] else ...[
        Text('Check that ${invite.label} matches the inviting device.'),
        TextButton(
            onPressed: disabled ? null : () => setState(_reset),
            child: const Text('Use full invitation')),
      ],
      TextField(
          controller: _code,
          enabled: !disabled,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          obscureText: !_reveal,
          decoration: InputDecoration(
              suffixIcon: IconButton(
                  tooltip: _reveal ? 'Hide code' : 'Show code',
                  onPressed: () => setState(() => _reveal = !_reveal),
                  icon:
                      Icon(_reveal ? Icons.visibility_off : Icons.visibility)),
              labelText: invite == null
                  ? 'Invitation from the other device'
                  : 'Private key (43 characters)')),
      const SizedBox(height: 12),
      const Text('This device will be the'),
      Wrap(spacing: 8, children: [
        for (final controller in [true, false])
          ChoiceChip(
              label: Text(controller ? 'Controller' : 'Player'),
              selected: _controller == controller,
              onSelected: disabled
                  ? null
                  : (_) => setState(() => _controller = controller)),
      ]),
      Text(_controller
          ? 'Music plays on the other device. Control it here.'
          : 'Music plays here. The other device can control it.'),
      for (final permission in DeviceLinkPermission.values)
        widget.permission(permission),
      FilledButton(
          onPressed: disabled || widget.permissions.isEmpty ? null : _connect,
          child: const Text('Connect and wait for approval')),
    ];
  }
}

class _PhoneFallback extends StatefulWidget {
  const _PhoneFallback(
      {super.key, required this.feature, required this.disabled});
  final DeviceLinkFeature feature;
  final bool disabled;

  @override
  State<_PhoneFallback> createState() => _PhoneFallbackState();
}

class _PhoneFallbackState extends State<_PhoneFallback> {
  final _endpoint = TextEditingController();
  bool _dialing = false;
  String? _error;

  @override
  void dispose() {
    _endpoint.dispose();
    super.dispose();
  }

  Future<void> _dial() async {
    if (_dialing || widget.disabled) return;
    final endpoint = _endpoint.text.trim();
    setState(() {
      _dialing = true;
      _error = null;
    });
    try {
      await widget.feature.dialPhone(endpoint);
    } catch (_) {
      if (mounted) {
        _error =
            'Check the address and port. Keep the phone waiting on the same network and try again.';
      }
    } finally {
      if (mounted) setState(() => _dialing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _dialing || widget.disabled;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Phone still waiting?'),
      children: [
        const Text(
            'Enter the address and port shown on the phone after you choose Connect and wait for approval.'),
        TextField(
            controller: _endpoint,
            enabled: !disabled,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _dial(),
            decoration: InputDecoration(
                labelText: 'Phone IPv4 address and port',
                hintText: '192.168.1.25:54321',
                errorMaxLines: 5,
                errorText: _error)),
        OutlinedButton(
            onPressed: disabled ? null : _dial,
            child: Text(_dialing ? 'Connecting…' : 'Connect to phone')),
      ],
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    // Center a square grid with four white modules of quiet zone on every side.
    final modules = image.moduleCount;
    final step = size.shortestSide / (modules + 8);
    final origin = Offset(
        (size.width - step * modules) / 2, (size.height - step * modules) / 2);
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(Offset.zero & size, paint..color = Colors.white);
    paint.color = Colors.black;
    for (int row = 0; row < modules; row++) {
      for (int col = 0; col < modules; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(
              (origin + Offset(step * col, step * row)) & Size.square(step),
              paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.image != image;
}
