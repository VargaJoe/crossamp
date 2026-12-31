// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'lyric_draft.dart';
import 'lyrics.dart';

/// Explicit, versioned Windows CPU install. The application and portable
/// packages never carry an inference executable or a model.
class WhisperDraft {
  WhisperDraft(this.parent);
  final Directory parent;
  Directory get home =>
      Directory(p.join(parent.path, 'whisper-1.8.2-tiny-5359861'));
  static const _runtime =
      'https://github.com/ggml-org/whisper.cpp/releases/download/v1.8.2/whisper-bin-x64.zip';
  static const _weights =
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-tiny.bin';
  static const _files = {
    'whisper-cli.exe':
        'DC1648751878E91ACB5CFAA69BD85CFF64EDE44497A108844AD9D4F106CB14E8',
    'ggml-base.dll':
        '3EEFA9A256A7EF4774EC07D553CCECB771498A92000D0DB7AB3443D79B795E86',
    'ggml-cpu.dll':
        '91240F9A352783312430E3B5D816621675AFD2DFB9DF28161BEA235C4B7F1CE3',
    'ggml.dll':
        '4F681CCA3014879E623B9B44F69B0864A9DDD530C32CE05C106105F4EEC0897A',
    'whisper.dll':
        '4155EDB6868810B56423CB0089FEE85F4E8739FB86053B269F4E7C6350EC61FF',
    'tiny.bin':
        'BE07E048E1E599AD46341C8D2A135645097A538221678B7ACDD1B1919C6E1B21',
    'runtime-notice.txt':
        'E562A2DDFAF8280537795AC5ECD34E3012B6582A147EF69BA6A6A5C08C84757D',
    'model-notice.txt':
        'B5D65A59060E68C4FF940E1EDDFA6F94B2D68FDF58ED7F4DD57721C997E35E9D',
  };
  HttpClient? _http;
  Process? _process;
  bool _cancelled = false;
  void cancel() {
    _cancelled = true;
    _http?.close(force: true);
    _process?.kill();
  }

  void _check() {
    if (_cancelled) throw StateError('Cancelled.');
  }

  Future<void> _verify(File f, String hash) async {
    if (await FileSystemEntity.type(f.path, followLinks: false) !=
            FileSystemEntityType.file ||
        (await sha256.bind(f.openRead()).first).toString().toUpperCase() !=
            hash) {
      throw StateError(
          'The local transcription files did not pass verification.');
    }
  }

  Future<void> _checkInstall(Directory dir) async {
    final names = await dir
        .list(followLinks: false)
        .map((e) => p.basename(e.path))
        .toSet();
    if (names.length != _files.length || !_files.keys.every(names.contains)) {
      throw StateError('Unexpected files in the local transcription tools.');
    }
    for (final item in _files.entries) {
      _check();
      await _verify(File(p.join(dir.path, item.key)), item.value);
    }
  }

  Future<void> _run(String exe, List<String> args, Directory cwd) async {
    _check();
    final process = await Process.start(exe, args,
        workingDirectory: cwd.path, mode: ProcessStartMode.normal);
    _process = process;
    if (_cancelled) process.kill();
    try {
      final drains = Future.wait(
          [process.stderr.drain<void>(), process.stdout.drain<void>()]);
      final exit = await process.exitCode;
      await drains;
      _check();
      if (exit != 0) {
        throw StateError(
            'Offline transcription failed. Check free space and the installed CPU tools.');
      }
    } finally {
      _process = null;
    }
  }

  Future<void> install(void Function(double) progress) async {
    if (!Platform.isWindows) throw UnsupportedError('Windows only');
    if (await home.exists()) {
      await _checkInstall(home);
      return;
    }
    await parent.create(recursive: true);
    final staging = await parent.createTemp('.install-');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 25);
    _http = client;
    int total = 0;
    try {
      Future<void> download(
          String url, String name, int maximum, String hash) async {
        _check();
        final request = await client.getUrl(Uri.parse(url));
        final response =
            await request.close().timeout(const Duration(seconds: 40));
        if (response.statusCode != 200 ||
            response.contentLength > maximum ||
            response.redirects.any(
                (r) => r.location.hasScheme && r.location.scheme != 'https')) {
          throw StateError('Cannot retrieve the verified transcription tools.');
        }
        final file = File(p.join(staging.path, name));
        final handle = await file.open(mode: FileMode.write);
        var size = 0;
        try {
          await for (final bytes
              in response.timeout(const Duration(seconds: 40))) {
            _check();
            size += bytes.length;
            if (size > maximum) throw StateError('Unexpected download size.');
            await handle.writeFrom(bytes);
            total += bytes.length;
            progress((total / 81600000).clamp(0, 0.99).toDouble());
          }
        } finally {
          await handle.close();
        }
        await _verify(file, hash);
      }

      await download(_runtime, 'runtime.zip', 3832432,
          'B1514EBC099765E39FA37EB780B92A140A94C86BB0B3B3D98226B38825979732');
      final tar =
          p.join(Platform.environment['SystemRoot']!, 'System32', 'tar.exe');
      await _run(
          tar,
          [
            '-xf',
            'runtime.zip',
            '--strip-components',
            '1',
            for (final name in _files.keys
                .where((s) => s.endsWith('.exe') || s.endsWith('.dll')))
              'Release/$name'
          ],
          staging);
      await File(p.join(staging.path, 'runtime.zip')).delete();
      await download(
          'https://raw.githubusercontent.com/ggml-org/whisper.cpp/v1.8.2/LICENSE',
          'runtime-notice.txt',
          8192,
          _files['runtime-notice.txt']!);
      await download(
          'https://raw.githubusercontent.com/openai/whisper/v20250625/LICENSE',
          'model-notice.txt',
          8192,
          _files['model-notice.txt']!);
      await download(_weights, 'tiny.bin', 77691713, _files['tiny.bin']!);
      await _checkInstall(staging);
      _check();
      await staging.rename(home.path);
      progress(1);
    } finally {
      client.close(force: true);
      _http = null;
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<({String text, int uncertain})> transcribe(
      File source, Directory job, int durationMs) async {
    await _checkInstall(home);
    final base = p.join(job.path, 'draft');
    await _run(
        p.join(home.path, 'whisper-cli.exe'),
        [
          '-m',
          p.join(home.path, 'tiny.bin'),
          '-f',
          source.absolute.path,
          '-l',
          'auto',
          '-ojf',
          '-of',
          base,
          '-np',
          '-ng',
          '-t',
          '4',
          '-ml',
          '62',
          '-sow',
          '-sns'
        ],
        home);
    final json = File('$base.json');
    if (await json.length() > 32 * 1024 * 1024) {
      throw const FormatException('Transcription is too large.');
    }
    return align(
        (jsonDecode(await json.readAsString()) as Map)['transcription'] as List,
        durationMs);
  }

  static ({String text, int uncertain}) align(List segments, int durationMs) {
    var last = -1, uncertain = 0;
    final lines = <String>[];
    for (final s in segments.whereType<Map>()) {
      final time = s['offsets']?['from'];
      final text = (s['text'] as String? ?? '')
          .trim()
          .replaceAll(RegExp(r'[\r\n]+'), ' ');
      if (time is! int ||
          time <= last ||
          time >= durationMs ||
          text.isEmpty ||
          text.startsWith('[') ||
          text.startsWith('(')) {
        continue;
      }
      final scores = (s['tokens'] as List? ?? [])
          .whereType<Map>()
          .where((t) => !(t['text'] as String? ?? '').startsWith('[_'))
          .map((t) => t['p'])
          .whereType<num>()
          .toList();
      final confidence =
          scores.isEmpty ? 0.0 : scores.reduce((a, b) => a + b) / scores.length;
      if (confidence < 0.25) {
        uncertain++;
        continue;
      }
      if (confidence < 0.65) uncertain++;
      lines.add('[${lyricTime(time)}]$text');
      last = time;
      if (lines.length > LyricSheet.maxCues) {
        throw const FormatException('Too many draft lines.');
      }
    }
    final result = lines.join('\n');
    if (utf8.encode(result).length > LyricSheet.maxBytes) {
      throw const FormatException('Draft too large.');
    }
    return (text: result, uncertain: uncertain);
  }
}
