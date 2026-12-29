// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

const _rate = 48000;
const _maxFrames = 30 * 60 * _rate;
const _hop = 1024;
const _blockBytes = 16 * _hop * 8; // stereo f32le

/// One local preparation at a time. The caller owns the job directory.
class StemWorker {
  StemWorker({required this.ffmpeg});
  final String ffmpeg;
  static StemWorker? _active;
  Process? _process;
  Isolate? _isolate;
  bool _cancelled = false;

  void cancel() {
    if (_active != this) return;
    _cancelled = true;
    _process?.kill();
    _isolate?.kill(priority: Isolate.immediate);
  }

  void _check() {
    if (_cancelled) throw StateError('Preparation cancelled.');
  }

  Future<void> prepare({
    required File source,
    File? guide,
    required bool separate,
    required Directory directory,
    required void Function(double) progress,
  }) async {
    if (_active != null) throw StateError('Preparation already running.');
    _active = this;
    _cancelled = false;
    final created = <File>[];
    final opened = <RandomAccessFile>[];
    Future<RandomAccessFile> output(String name) async {
      final file = File(p.join(directory.path, name));
      await file.create(exclusive: true);
      created.add(file);
      final handle = await file.open(mode: FileMode.write);
      opened.add(handle);
      await handle.writeFrom(Uint8List(44));
      return handle;
    }

    try {
      if (guide != null && separate) {
        throw ArgumentError('Choose supplied stems or automatic separation.');
      }
      for (final file in [source, if (guide != null) guide]) {
        if (file.absolute.path.startsWith(r'\\') ||
            await FileSystemEntity.type(file.path) !=
                FileSystemEntityType.file) {
          throw const FormatException('Choose a local audio file.');
        }
      }
      if (guide != null &&
          await FileSystemEntity.identical(source.path, guide.path)) {
        throw const FormatException('Choose a separate guide file.');
      }
      progress(0);
      _check();
      final backing = await output('backing.wav');
      final vocal =
          separate || guide != null ? await output('guide.wav') : null;
      final frames = await _decode(source, backing, separate ? vocal : null,
          (v) => progress(guide == null ? v : v / 2));
      if (guide != null) {
        progress(.5);
        final count =
            await _decode(guide, vocal!, null, (v) => progress(.5 + v / 2));
        if (count != frames) {
          throw const FormatException('Backing and guide lengths differ.');
        }
      }
      while (opened.isNotEmpty) {
        final handle = opened.last;
        if (await handle.length() != 44 + frames * 4) {
          throw const FormatException('Incomplete stem.');
        }
        await handle.setPosition(0);
        await handle.writeFrom(_header(frames));
        await opened.removeLast().close();
      }
      _check();
      progress(1);
      _check();
    } catch (_) {
      for (final file in opened) {
        try {
          await file.close();
        } on FileSystemException {
          // Attempt cleanup of all other outputs as well.
        }
      }
      for (final file in created) {
        try {
          await file.delete();
        } on FileSystemException {
          // The caller can retry job-directory cleanup.
        }
      }
      _check();
      rethrow;
    } finally {
      _active = null;
    }
  }

  Future<int> _decode(File input, RandomAccessFile backing,
      RandomAccessFile? vocal, void Function(double) progress) async {
    _check();
    final replies = ReceivePort();
    final events = StreamIterator<dynamic>(replies);
    Future<Object> receive() async {
      final ok = await events.moveNext();
      _check();
      if (!ok || events.current == null || events.current is List) {
        throw StateError('Audio conversion stopped unexpectedly.');
      }
      if (events.current is String) throw FormatException(events.current);
      return events.current;
    }

    try {
      _isolate = await Isolate.spawn(
          _convert, (replies.sendPort, vocal != null),
          onExit: replies.sendPort, onError: replies.sendPort);
      _check();
      final port = await receive() as SendPort;
      // The bundled audio-only FFmpeg exposes just the f32le encoder/muxer.
      // Exclude playlists and network protocols even for mislabeled inputs.
      final process = _process = await Process.start(ffmpeg, [
        '-nostdin',
        '-v',
        'error',
        '-xerror',
        '-protocol_whitelist',
        'file',
        '-format_whitelist',
        'aac,ac3,eac3,flac,mp3,wav,aiff,ogg,mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,mpegts,asf,ape,wv,tta,dsf,dsdiff,amr,au',
        '-threads',
        '1',
        '-i',
        input.absolute.path,
        '-map',
        '0:a:0',
        '-ac',
        '2',
        '-ar',
        '48000',
        '-f',
        'f32le',
        'pipe:1',
      ]);
      final stderrDone = process.stderr.drain<void>();
      int bytes = 0;
      Future<void> send(Uint8List data, bool last) async {
        _check();
        port.send((data, last));
        final pair = await receive() as (Uint8List, Uint8List?);
        await backing.writeFrom(pair.$1);
        if (vocal != null) await vocal.writeFrom(pair.$2!);
        // Raw audio has no duration metadata. Report a monotone estimate
        // based on processed time, reserving completion for finalized WAVs.
        final seconds = bytes / (8 * _rate);
        progress(seconds / (seconds + 60));
      }

      try {
        _check();
        final block = Uint8List(_blockBytes);
        var used = 0;
        await for (final chunk in process.stdout) {
          _check();
          bytes += chunk.length;
          if (bytes > _maxFrames * 8) {
            throw const FormatException('Audio exceeds 30 minutes.');
          }
          for (int offset = 0; offset < chunk.length;) {
            final n = math.min(chunk.length - offset, block.length - used);
            block.setRange(used, used + n, chunk, offset);
            offset += n;
            used += n;
            if (used == block.length) {
              await send(block, false);
              used = 0;
            }
          }
        }
        if (await process.exitCode != 0 || bytes == 0 || bytes % 8 != 0) {
          throw const FormatException('Unable to decode local audio.');
        }
        await send(Uint8List.sublistView(block, 0, used), true);
        return bytes ~/ 8;
      } finally {
        process.kill();
        await process.exitCode;
        await stderrDone;
        _process = null;
      }
    } finally {
      _isolate?.kill(priority: Isolate.immediate);
      _isolate = null;
      replies.close();
      await events.cancel();
    }
  }
}

Uint8List _header(int frames) {
  final bytes = Uint8List(44);
  final view = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bytes.setRange(8, 16, 'WAVEfmt '.codeUnits);
  bytes.setRange(36, 40, 'data'.codeUnits);
  view
    ..setUint32(4, 36 + frames * 4, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 2, Endian.little)
    ..setUint32(24, _rate, Endian.little)
    ..setUint32(28, _rate * 4, Endian.little)
    ..setUint16(32, 4, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, frames * 4, Endian.little);
  return bytes;
}

// Windows uses little-endian typed arrays. Only one block can be in flight.
void _convert((SendPort, bool) args) async {
  final port = ReceivePort();
  final center = args.$2 ? _CenterMask() : null;
  args.$1.send(port.sendPort);
  await for (final message in port) {
    final (data, last) = message as (Uint8List, bool);
    final input = Float32List.sublistView(data);
    if (input.any((x) => !x.isFinite)) {
      args.$1.send('Invalid audio samples.');
      return;
    }
    if (center == null) {
      final pcm = Int16List(input.length);
      for (var i = 0; i < input.length; ++i) {
        pcm[i] = _pcm(input[i]);
      }
      args.$1.send((Uint8List.sublistView(pcm), null));
    } else {
      final result = center.process(input, last);
      if (last && !center.stereo) {
        args.$1.send('Automatic separation requires stereo audio.');
        return;
      }
      args.$1.send(result);
    }
    if (last) return;
  }
}

int _pcm(double value) => (value * 32768).round().clamp(-32768, 32767);

/// Experimental stereo center extraction. Center-panned instruments can leak
/// into the guide and wide vocals can remain in the backing.
class _CenterMask {
  static const n = _hop * 2;
  final _left = Float64List(n), _right = Float64List(n);
  final _real = Float64List(n), _imag = Float64List(n);
  final _tail = Float64List(_hop);
  final _window = Float64List(n);
  final _cos = Float64List(_hop), _sin = Float64List(_hop);
  final _band = Float64List(_hop);
  bool stereo = false;
  bool _started = false;
  int _pending = 0;

  _CenterMask() {
    for (var k = 0; k < n; ++k) {
      // Square-root Hann analysis and synthesis windows, 50% overlap.
      _window[k] = math.sin(math.pi * k / n);
      if (k >= _hop) continue;
      _cos[k] = math.cos(2 * math.pi * k / n);
      _sin[k] = math.sin(2 * math.pi * k / n);
      final hz = k * _rate / n;
      _band[k] =
          ((hz - 90) / 110).clamp(0, 1) * ((11000 - hz) / 4000).clamp(0, 1);
    }
  }

  (Uint8List, Uint8List) process(Float32List input, bool last) {
    final frames = input.length ~/ 2;
    final count = _pending + frames - (last ? 0 : _hop);
    final backing = Int16List(count * 2), vocal = Int16List(count * 2);
    var out = 0;
    // Prime with zeroes, then flush exactly the pending frames at EOF.
    for (var start = 0;
        start < frames || (last && _pending > 0);
        start += _hop) {
      final size = (frames - start).clamp(0, _hop);
      for (var i = 0; i < _hop; ++i) {
        _left[i] = _left[i + _hop];
        _right[i] = _right[i + _hop];
        final index = 2 * (start + i);
        final l = _left[i + _hop] = i < size ? input[index] : 0.0;
        final r = _right[i + _hop] = i < size ? input[index + 1] : 0.0;
        if ((l - r).abs() > 1e-4) stereo = true;
      }
      _estimate();
      for (var i = 0; i < _hop; ++i) {
        if (i < _pending) {
          final l = _pcm(_left[i]), r = _pcm(_right[i]);
          // Keep the analysis window from leaking into silent start padding.
          _started |= l != 0 || r != 0;
          final sample = _started ? _real[i] * _window[i] / n + _tail[i] : 0.0;
          // Limit the estimate, never independently normalize stems. This
          // keeps both residual channels representable and the sum exact.
          final v = _pcm(sample)
              .clamp(math.max(l, r) - 32767, math.min(l, r) + 32768);
          vocal[out] = vocal[out + 1] = v;
          backing[out++] = l - v;
          backing[out++] = r - v;
        }
        _tail[i] = _real[i + _hop] * _window[i + _hop] / n;
      }
      _pending = size;
    }
    return (Uint8List.sublistView(backing), Uint8List.sublistView(vocal));
  }

  void _estimate() {
    // Pack mid and side into one complex FFT. Recover each real spectrum
    // from conjugate bin pairs, then keep only mid-dominant frequencies.
    for (var i = 0; i < n; ++i) {
      _real[i] = (_left[i] + _right[i]) * .5 * _window[i];
      _imag[i] = (_left[i] - _right[i]) * .5 * _window[i];
    }
    _fft(false);
    _real[0] = _real[_hop] = _imag[0] = _imag[_hop] = 0;
    for (var k = 1; k < _hop; ++k) {
      final j = n - k;
      final mr = (_real[k] + _real[j]) * .5;
      final mi = (_imag[k] - _imag[j]) * .5;
      final sr = (_imag[k] + _imag[j]) * .5;
      final si = (_real[j] - _real[k]) * .5;
      final mid = mr * mr + mi * mi;
      final side = sr * sr + si * si;
      final mask = _band[k] * mid / (mid + 16 * side + 1e-12);
      _real[k] = _real[j] = mr * mask;
      _imag[k] = mi * mask;
      _imag[j] = -_imag[k];
    }
    _fft(true);
  }

  // In-place radix-2 FFT. Normalize during overlap-add.
  void _fft(bool inverse) {
    for (int i = 1, j = 0; i < n; ++i) {
      var bit = _hop;
      while (j & bit != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        final r = _real[i], im = _imag[i];
        _real[i] = _real[j];
        _imag[i] = _imag[j];
        _real[j] = r;
        _imag[j] = im;
      }
    }
    for (int width = 2; width <= n; width *= 2) {
      final half = width ~/ 2, step = n ~/ width;
      for (int base = 0; base < n; base += width) {
        for (int k = 0; k < half; ++k) {
          final a = base + k, b = a + half;
          final c = _cos[k * step];
          final s = inverse ? _sin[k * step] : -_sin[k * step];
          final r = _real[b] * c - _imag[b] * s;
          final im = _imag[b] * c + _real[b] * s;
          _real[b] = _real[a] - r;
          _imag[b] = _imag[a] - im;
          _real[a] += r;
          _imag[a] += im;
        }
      }
    }
  }
}
