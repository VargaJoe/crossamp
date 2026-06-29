import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/src/rust/api/simple.dart';
import 'package:cross_amp/src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CrossAmp',
      home: const SmokeTestPage(),
    );
  }
}

class SmokeTestPage extends StatefulWidget {
  const SmokeTestPage({super.key});

  @override
  State<SmokeTestPage> createState() => _SmokeTestPageState();
}

class _SmokeTestPageState extends State<SmokeTestPage> {
  String _bridgeStatus = 'Initializing Rust bridge...';
  String _skinStatus = '';
  SkinImageCache? _skin;

  @override
  void initState() {
    super.initState();
    _initializeBridge();
  }

  Future<void> _initializeBridge() async {
    try {
      await RustLib.init();
      final result = ping(value: 'hello');
      if (!mounted) return;
      setState(() => _bridgeStatus = 'Bridge OK: $result');
    } catch (error) {
      if (!mounted) return;
      setState(() => _bridgeStatus = 'Rust init failed: $error');
    }
  }

  Future<void> _pickAndLoadSkin() async {
    setState(() => _skinStatus = 'Picking file...');
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['wsz'],
      dialogTitle: 'Select a .wsz Winamp skin',
    );
    if (result == null || result.files.single.path == null) {
      setState(() => _skinStatus = 'No file selected.');
      return;
    }

    final path = result.files.single.path!;
    setState(() => _skinStatus = 'Loading: $path');

    try {
      final cache = await SkinService.instance.loadFromFile(path);
      if (!mounted) return;
      setState(() {
        _skin = cache;
        _skinStatus =
            'Loaded OK - main.bmp: ${cache.mainBmp.width}x${cache.mainBmp.height}px';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _skinStatus = 'Error: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text(
          'CrossAmp - Story02 Skin Parser Test',
          style: TextStyle(color: Colors.green, fontSize: 13),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _bridgeStatus,
              style: const TextStyle(color: Colors.green, fontSize: 13),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade900,
                foregroundColor: Colors.green,
              ),
              onPressed: _pickAndLoadSkin,
              icon: const Icon(Icons.folder_open, size: 16),
              label: const Text('Pick .wsz skin file'),
            ),
            const SizedBox(height: 8),
            if (_skinStatus.isNotEmpty)
              Text(
                _skinStatus,
                style: TextStyle(
                  color: _skinStatus.startsWith('Error') ? Colors.red : Colors.green,
                  fontSize: 12,
                ),
              ),
            if (_skin != null) ...[
              const SizedBox(height: 16),
              const Text(
                'Composite preview (player + EQ + playlist):',
                style: TextStyle(color: Colors.grey, fontSize: 11),
              ),
              const SizedBox(height: 4),
              _SkinCompositePreview(skin: _skin!),
              const SizedBox(height: 12),
              const Text(
                'Loaded bitmaps:',
                style: TextStyle(color: Colors.grey, fontSize: 11),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _SkinTile(label: 'main.bmp', image: _skin!.mainBmp),
                  _SkinTile(label: 'eqmain.bmp', image: _skin!.eqMain),
                  _SkinTile(label: 'pledit.bmp', image: _skin!.pledit),
                  _SkinTile(label: 'cbuttons.bmp', image: _skin!.cbuttons),
                  _SkinTile(label: 'titlebar.bmp', image: _skin!.titleBar),
                  _SkinTile(label: 'posbar.bmp', image: _skin!.posBar),
                  _SkinTile(label: 'nums_ex.bmp', image: _skin!.numbers),
                  _SkinTile(label: 'playpaus.bmp', image: _skin!.playPaus),
                  _SkinTile(label: 'shufrep.bmp', image: _skin!.shufRep),
                  _SkinTile(label: 'volume.bmp', image: _skin!.volume),
                  _SkinTile(label: 'balance.bmp', image: _skin!.balance),
                  _SkinTile(label: 'monoster.bmp', image: _skin!.monoster),
                  _SkinTile(label: 'text.bmp', image: _skin!.text),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SkinCompositePreview extends StatelessWidget {
  const _SkinCompositePreview({required this.skin});

  final SkinImageCache skin;

  @override
  Widget build(BuildContext context) {
    const spacing = 8.0;
    final width = (skin.mainBmp.width > skin.eqMain.width ? skin.mainBmp.width : skin.eqMain.width).toDouble();
    final playlistWidth = skin.pledit.width.toDouble();
    final totalWidth = width + spacing + playlistWidth;
    final totalHeight = skin.mainBmp.height.toDouble() + spacing + skin.eqMain.height.toDouble();

    return Container(
      width: totalWidth,
      height: totalHeight,
      decoration: BoxDecoration(
        border: Border.all(color: Colors.green.shade700),
        color: const Color(0xFF050505),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: RawImage(image: skin.mainBmp, fit: BoxFit.none),
          ),
          Positioned(
            left: 0,
            top: skin.mainBmp.height.toDouble() + spacing,
            child: RawImage(image: skin.eqMain, fit: BoxFit.none),
          ),
          Positioned(
            left: width + spacing,
            top: 0,
            child: RawImage(image: skin.pledit, fit: BoxFit.none),
          ),
          Positioned(
            left: width + spacing + 6,
            top: 8,
            child: RawImage(image: skin.text, fit: BoxFit.none),
          ),
        ],
      ),
    );
  }
}

class _SkinTile extends StatelessWidget {
  const _SkinTile({required this.label, required this.image});

  final String label;
  final dynamic image;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 220,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.green.shade800),
        color: const Color(0xFF101010),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.green, fontSize: 11)),
          const SizedBox(height: 4),
          SizedBox(
            height: 72,
            width: 208,
            child: FittedBox(
              alignment: Alignment.topLeft,
              fit: BoxFit.contain,
              child: RawImage(image: image, fit: BoxFit.none),
            ),
          ),
        ],
      ),
    );
  }
}
