// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cross_amp/services/karaoke/stem_worker.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic PCM only. A silent lead-in, center tone, hard-panned tone and bass.
Uint8List _signal(int frames, {int gain = 2, bool mono = false}) {
  final bytes = Uint8List(44 + frames * 4);
  final header = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bytes.setRange(8, 16, 'WAVEfmt '.codeUnits);
  bytes.setRange(36, 40, 'data'.codeUnits);
  header
    ..setUint32(4, bytes.length - 8, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 2, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, 192000, Endian.little)
    ..setUint16(32, 4, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, bytes.length - 44, Endian.little);
  final samples = Int16List.sublistView(bytes, 44);
  for (int i = 4096; i < frames; ++i) {
    final t = 2 * math.pi * i / 48000;
    final center = 4000 * (math.sin(500 * t) + math.sin(50 * t));
    final left = mono ? 0 : 4000 * math.sin(2000 * t);
    samples[i * 2] = ((center + left) * gain).round();
    samples[i * 2 + 1] = (center * gain).round();
  }
  return bytes;
}

void main() {
  final ffmpeg = Platform.environment['CROSSAMP_FFMPEG_PATH'] ??
      'build/windows/x64/runner/Release/ffmpeg.exe';
  final worker = StemWorker(ffmpeg: File(ffmpeg).absolute.path);
  late Directory job;
  File file(String name) => File('${job.path}/$name');
  late File source;
  setUp(() async {
    job = await Directory.systemTemp.createTemp('crossamp test ');
    source = await file('sáv.wav').writeAsBytes(_signal(57789));
  });
  tearDown(() => job.delete(recursive: true));

  test('never overwrites a pre-existing output or leaves partial siblings',
      () async {
    final original = await file('guide.wav').writeAsString('keep');
    await expectLater(
        worker.prepare(
            source: source, separate: true, directory: job, progress: (_) {}),
        throwsA(isA<FileSystemException>()));
    expect(await original.readAsString(), 'keep');
    expect(await file('backing.wav').exists(), isFalse);
    expect(await source.length(), 44 + 57789 * 4);
  });

  group('local audio conversion', () {
    test('manual stems preserve exact padding, PCM, gain and canonical header',
        () async {
      final guide =
          await file('input.wav').writeAsBytes(_signal(57789, gain: 1));
      final values = <double>[];
      await worker.prepare(
          source: source,
          guide: guide,
          separate: false,
          directory: job,
          progress: values.add);
      expect(values.first, 0);
      expect(values.last, 1);
      expect(values, orderedEquals([...values]..sort()));
      expect(
          await file('backing.wav').readAsBytes(), await source.readAsBytes());
      expect(await file('guide.wav').readAsBytes(), await guide.readAsBytes());
    });

    test('rejects a one-frame mismatch and removes both derivatives', () async {
      final guide = await file('input.wav').writeAsBytes(_signal(57788));
      await expectLater(
          worker.prepare(
              source: source,
              guide: guide,
              separate: false,
              directory: job,
              progress: (_) {}),
          throwsFormatException);
      expect(await file('backing.wav').exists(), isFalse);
      expect(await file('guide.wav').exists(), isFalse);
      expect(await guide.exists(), isTrue);
    });

    test('separates center, protects bass and side, reconstructs all frames',
        () async {
      await worker.prepare(
          source: source, separate: true, directory: job, progress: (_) {});
      final input = Int16List.sublistView(await source.readAsBytes(), 44);
      final backing =
          Int16List.sublistView(await file('backing.wav').readAsBytes(), 44);
      final guide =
          Int16List.sublistView(await file('guide.wav').readAsBytes(), 44);
      expect(backing.length, input.length);
      expect(guide.length, input.length);
      expect(guide.take(4096 * 2), everyElement(0));
      expect(backing.take(4096 * 2), everyElement(0));
      for (var i = 0; i < input.length; ++i) {
        if (input[i] != backing[i] + guide[i]) fail('Sample mismatch at $i');
      }
      double amplitude(int hz) {
        double sum = 0;
        for (int i = 7200; i < 55200; ++i) {
          sum += guide[i * 2] * math.sin(2 * math.pi * i * hz / 48000);
        }
        return sum / 24000;
      }

      expect(amplitude(500), closeTo(8000, 200));
      expect(amplitude(50).abs(), lessThan(200));
      expect(amplitude(2000).abs(), lessThan(800));
    });

    test('flushes an exact block at EOF without padding', () async {
      await source.writeAsBytes(_signal(16384));
      await worker.prepare(
          source: source, separate: true, directory: job, progress: (_) {});
      expect(await file('guide.wav').length(), await source.length());
      expect(await file('backing.wav').length(), await source.length());
    });

    test('decode failure preserves the source and removes partial audio',
        () async {
      await source.writeAsString('not audio');
      await expectLater(
          worker.prepare(
              source: source, separate: true, directory: job, progress: (_) {}),
          throwsFormatException);
      expect(await source.readAsString(), 'not audio');
      expect(await file('guide.wav').exists(), isFalse);
      expect(await file('backing.wav').exists(), isFalse);
    });

    test('rejects automatic extraction from identical channels', () async {
      await source.writeAsBytes(_signal(16384, mono: true));
      await expectLater(
          worker.prepare(
              source: source, separate: true, directory: job, progress: (_) {}),
          throwsFormatException);
      expect(await file('guide.wav').exists(), isFalse);
      expect(await file('backing.wav').exists(), isFalse);
    });

    test('single job, cancellation during DSP, cleanup and retry without guide',
        () async {
      final first = worker.prepare(
          source: source,
          separate: true,
          directory: job,
          progress: (value) {
            if (value > 0) worker.cancel();
          });
      await expectLater(
          StemWorker(ffmpeg: ffmpeg).prepare(
              source: source,
              separate: false,
              directory: job,
              progress: (_) {}),
          throwsStateError);
      await expectLater(first, throwsStateError);
      expect(await file('guide.wav').exists(), isFalse);
      expect(await file('backing.wav').exists(), isFalse);
      await worker.prepare(
          source: source, separate: false, directory: job, progress: (_) {});
      expect(await file('guide.wav').exists(), isFalse);
      expect(
          await file('backing.wav').readAsBytes(), await source.readAsBytes());
    });
  },
      skip: File(ffmpeg).existsSync()
          ? false
          : 'Set CROSSAMP_FFMPEG_PATH to the bundled executable.');
}
