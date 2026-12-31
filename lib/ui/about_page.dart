// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/release_metadata.dart';
import 'bundled_notice_document.dart';
import 'feature_chrome.dart';

/// Readable app-owned pages leave the original skin artwork untouched.
class CrossAmpAboutPage extends StatelessWidget {
  const CrossAmpAboutPage({super.key, required this.android});
  final bool android;

  Future<void> _asset(BuildContext context, String title, String asset) =>
      Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) =>
              BundledNoticePage(title: title, asset: asset, android: android)));

  @override
  Widget build(BuildContext context) => CrossAmpPage(
      automaticallyImplyLeading: !android,
      title: 'About CrossAmp',
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Image.asset('assets/branding/crossamp-mark.png',
              width: 64, height: 64, semanticLabel: 'CrossAmp mark'),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text('CrossAmp $crossAmpVersion',
                    style: Theme.of(context).textTheme.titleLarge),
                if (!android && Platform.isLinux)
                  const Text('Linux · experimental beta'),
                const SizedBox(height: 8),
                const Text(crossAmpTagline),
              ])),
        ]),
        const SizedBox(height: 8),
        const Text(crossAmpCopyright),
        const SizedBox(height: 8),
        const Text('An independent hobby music player. CrossAmp is not '
            'affiliated with Winamp, MilkDrop or projectM. Their names and '
            'third-party components belong to their respective owners.'),
        const SizedBox(height: 12),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: const Text('CrossAmp Code License 2.0'),
            subtitle: Text(!android && Platform.isLinux
                ? 'Linux source checkout · See dependency notices for the source revision.'
                : 'Application source: CrossAmp-source.zip alongside the matching release.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                _asset(context, 'CrossAmp Code License 2.0', 'LICENSE')),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy & local data'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => _PrivacyPage(android: android)))),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.article_outlined),
            title: const Text('Native libraries & bundled assets'),
            subtitle: const Text('projectM, GLEW and other component notices'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => _NativeNoticesPage(android: android)))),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.inventory_2_outlined),
            title: const Text('Release dependency notices'),
            subtitle:
                const Text('Licenses, source availability & RC limitations'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => _ReleaseNoticesPage(android: android)))),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.list_alt),
            title: const Text('Android streaming and QR licenses'),
            subtitle: const Text('Media3, Guava, ZXing & source locations'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _asset(context, 'Android streaming and QR licenses',
                'assets/visualizations/licenses/Android-streaming-NOTICES.txt')),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.list_alt),
            title: const Text('Flutter & package licenses'),
            trailing: const Icon(Icons.chevron_right),
            // Read the notices from this exact build, never a previous audit.
            onTap: () =>
                _asset(context, 'Flutter & package licenses', 'NOTICES.Z')),
      ])));
}

class _ReleaseNoticesPage extends StatelessWidget {
  const _ReleaseNoticesPage({required this.android});
  final bool android;

  @override
  Widget build(BuildContext context) => CrossAmpPage(
      automaticallyImplyLeading: !android,
      title: 'Release dependency notices',
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        const SelectableText('Symphonia components use MPL-2.0; their licence '
            'and corresponding-source locations are listed in the release '
            'dependency notices.'),
        const SizedBox(height: 12),
        if (!android && Platform.isLinux)
          const SelectableText('This Linux beta includes the dependency '
              'index and license texts. The source revision is listed in the '
              'index. Dependency paths refer to build/linux/notices in the '
              'build tree. Run bash tools/linux/build.sh to regenerate them.')
        else ...[
          const SelectableText(
              'The notice paths refer to the companion release '
              'source and notice bundle. The application embeds the notice index '
              'and full copied licence texts, not the corresponding-source '
              'archives. Source materials are only partially collected for this '
              'release candidate; unresolved distribution obligations are listed '
              'in the inventory.'),
          const SizedBox(height: 12),
          const SelectableText(
              'CrossAmp $crossAmpVersion is a release candidate. '
              'The inventory records available evidence and remaining release '
              'checks; it is not a licence-compliance certification.'),
        ],
        const SizedBox(height: 12),
        for (final (title, filename) in [
          (
            'Dependency inventory & source locations',
            'THIRD_PARTY_NOTICES.txt'
          ),
          ('Full dependency license texts', 'LICENSE_TEXTS.txt'),
        ])
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                  builder: (_) => BundledNoticePage(
                      title: title,
                      asset: 'assets/release-notices/$filename',
                      android: android)))),
      ])));
}

class _PrivacyPage extends StatelessWidget {
  const _PrivacyPage({required this.android});
  final bool android;

  @override
  Widget build(BuildContext context) => CrossAmpPage(
      automaticallyImplyLeading: !android,
      title: 'Privacy & local data',
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        const SelectableText('CrossAmp stores the playlist, playback settings, '
            'skin selection and visualization preferences on this device. '
            'Playlist entries can contain local file locations or media URLs. '
            'Exported playlists include the selected entries; review them '
            'before sharing.'),
        const SizedBox(height: 16),
        SelectableText(android
            ? 'On Android, files and folders chosen through the system picker '
                'are copied into app-managed storage for later use. Imported '
                'audio, skins, presets and images can remain there after an '
                'entry is removed from the playlist.'
            : Platform.isLinux
                ? 'On Linux, CrossAmp reads local audio and skins from the '
                    'locations you choose. Settings are stored in the XDG '
                    'data directory. Playback uses the default audio output.'
                : 'On Windows, local audio and skin files are read from the '
                    'locations you choose. Imported visualization presets and '
                    'images are copied into app-managed storage.'),
        const SizedBox(height: 16),
        const SelectableText('Playing HTTP media or live streams contacts the '
            'URL you provide and may follow redirects or fetch playlist '
            'segments. The destination servers receive the connection and can '
            'see your IP address.'),
        const SizedBox(height: 16),
        const SelectableText('Searching lyrics sends the search text you enter '
            'to LRCLIB. The service can see your IP address. Audio files and '
            'local file paths are not sent. Accepted lyrics are stored on this '
            'device and remain available offline.'),
        const SizedBox(height: 16),
        const SelectableText(
            'Device link accepts connections only when enabled. Each invitation '
            'can optionally announce its local address, port, ID and expiry on '
            'your private network. The pairing key stays private. Discovery '
            'listens for up to 12 seconds. Your library is never shared '
            'automatically.'),
        const SizedBox(height: 16),
        if (android || Platform.isWindows) ...[
          SelectableText(android
              ? 'Optional QR scanning uses the Android camera on this device. '
                  'If you remember a device, Android Keystore protects the key '
                  'used to encrypt its pairing record.'
              : 'If you remember a device, Windows DPAPI protects its pairing '
                  'record.'),
          const SelectableText('The local record includes the pairing secret, '
              'device name, role, grants, local IP address, ports and '
              'reconnection preference. Saving it does not start a listener.'),
          const SizedBox(height: 16),
        ],
        const SelectableText(
            'System logs are kept in memory during the session '
            'and can include playback or import errors. Imported copies and '
            'saved preferences use device storage; manage them with your '
            'operating system’s app-data controls.'),
      ])));
}

class _NativeNoticesPage extends StatelessWidget {
  const _NativeNoticesPage({required this.android});
  final bool android;
  static const notices = <(String, String)>[
    ('Distribution & asset notices', 'assets/visualizations/NOTICE.md'),
    (
      'CrossAmp artwork, skins & visualizations 1.1',
      'licenses/CrossAmp-artwork.txt'
    ),
    (
      'projectM copyright & license',
      'assets/visualizations/licenses/projectM-COPYING.txt'
    ),
    ('GNU LGPL 2.1', 'assets/visualizations/licenses/projectM-LGPL-2.1.txt'),
    ('GNU LGPL 3', 'assets/visualizations/licenses/LGPL-3.0.txt'),
    ('GNU GPL 3', 'assets/visualizations/licenses/GPL-3.0.txt'),
    ('GLEW', 'assets/visualizations/licenses/GLEW-LICENSE.txt'),
    ('HLSL parser · MIT', 'assets/visualizations/licenses/hlslparser-MIT.txt'),
    (
      'projectm-eval · MIT',
      'assets/visualizations/licenses/projectm-eval-MIT.txt'
    ),
    ('GLM · MIT', 'assets/visualizations/licenses/GLM-0.9.9.0-MIT.txt'),
    ('SOIL2 & stb notices', 'assets/visualizations/licenses/SOIL2-NOTICE.txt'),
    (
      'SOIL2 image helper · MIT',
      'assets/visualizations/licenses/SOIL2-image-helper-MIT.txt'
    ),
    ('Apache License 2.0', 'assets/visualizations/licenses/Apache-2.0.txt'),
  ];

  @override
  Widget build(BuildContext context) => CrossAmpPage(
      automaticallyImplyLeading: !android,
      title: 'Native libraries & bundled assets',
      body: SafeArea(
          child: ListView(children: [
        const Padding(
            padding: EdgeInsets.all(16),
            child: Text('CrossAmp uses the projectM visualization library and '
                'bundled presets. These components retain their own licenses. '
                'The LGPL library licenses permit modification and reverse '
                'engineering for debugging those modifications. See the '
                'distribution notice for corresponding source and build '
                'materials supplied with the release.')),
        for (final (title, filename) in notices)
          ListTile(
              title: Text(title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                  builder: (_) => BundledNoticePage(
                      title: title, asset: filename, android: android)))),
      ])));
}

class BundledNoticePage extends StatefulWidget {
  const BundledNoticePage(
      {super.key,
      required this.title,
      required this.asset,
      this.android = false});
  final String title, asset;
  final bool android;

  @override
  State<BundledNoticePage> createState() => _BundledNoticePageState();
}

class _BundledNoticePageState extends State<BundledNoticePage> {
  late final Future<BundledNoticeDocument> _document = _load();

  Future<BundledNoticeDocument> _load() async {
    if (widget.asset == 'NOTICES.Z') {
      final bundle = await rootBundle.load(widget.asset);
      final data = gzip.decode(Uint8List.sublistView(bundle));
      return BundledNoticeDocument(utf8.decode(data));
    }
    return BundledNoticeDocument(await rootBundle.loadString(widget.asset));
  }

  @override
  Widget build(BuildContext context) => CrossAmpPage(
      automaticallyImplyLeading: !widget.android,
      title: widget.title,
      body: SafeArea(
          child: FutureBuilder<BundledNoticeDocument>(
              future: _document,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                      child: Text('This bundled notice could not be opened.'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final document = snapshot.data!;
                return ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: document.chunkCount,
                    itemBuilder: (_, index) => SelectableText(
                        document.chunk(index),
                        style: const TextStyle(fontSize: 14, height: 1.4)));
              })));
}
