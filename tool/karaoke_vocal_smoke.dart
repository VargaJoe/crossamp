// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:io';

import 'package:cross_amp/services/karaoke/vocal_session.dart';
import 'package:cross_amp/src/rust/frb_generated.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

/// Exercise the packaged Windows DLL without opening any real input.
void main() {
  test('release bridge enumerates inputs, rejects stale IDs and recovers WAV',
      () async {
    final dll = Platform.environment['CROSSAMP_VOCAL_DLL']!;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dll));
    final dir = await Directory.systemTemp.createTemp('crossamp-vocal-');
    try {
      final port = VocalPort(dir.path);
      final inputs = await port.devices();
      expect(inputs.every((d) => (d['id'] as String).isNotEmpty), true);
      const settings = {
        'music': 1.0,
        'gain': 1.0,
        'monitor': false,
        'muted': false,
        'echo': 0.0,
        'reverb': 0.0
      };
      Future<VocalMap> invoke(String op) =>
          port.control(op, 'missing-input-for-test', 1, settings, const {});
      expect((await invoke('status'))['active'], false);
      await expectLater(invoke('enable'), throwsA(anything));
      expect((await invoke('status'))['active'], false);
      expect(await port.takes('list', ''), isEmpty);
      const id = '1234567890123-1234567890abcdef';
      final part = await Directory(path.join(dir.path, '$id.part')).create();
      await File(path.join(part.path, 'metadata.txt')).writeAsString(
          'schema=1\nsource="fixture"\nstart_ms=0\ntempo_percent=100\nsemitones=0\ncompensation_ms=0\ndry=true\nmix=false\nsample_rate=48000\nformat=PCM16\n');
      final wav = ByteData(44 + 960);
      void text(int i, String s) =>
          wav.buffer.asUint8List().setAll(i, s.codeUnits);
      void u16(int i, int v) => wav.setUint16(i, v, Endian.little);
      void u32(int i, int v) => wav.setUint32(i, v, Endian.little);
      text(0, 'RIFF');
      u32(4, 36);
      text(8, 'WAVEfmt ');
      u32(16, 16);
      u16(20, 1);
      u16(22, 1);
      u32(24, 48000);
      u32(28, 96000);
      u16(32, 2);
      u16(34, 16);
      text(36, 'data');
      await File(path.join(part.path, 'dry.wav'))
          .writeAsBytes(wav.buffer.asUint8List());
      expect((await port.takes('list', '')).single['partial'], true);
      final take = (await port.takes('recover', id)).single;
      expect(take['frames'], 480);
      expect(take['incomplete'], true);
      expect(take['partial'], false);
      final bytes =
          await File(path.join(dir.path, id, 'dry.wav')).readAsBytes();
      expect(ByteData.sublistView(bytes).getUint32(40, Endian.little), 960);
      await expectLater(port.takes('discard', id), throwsA(anything));
      expect((await port.takes('list', '')).length, 1);
    } finally {
      await dir.delete(recursive: true);
      RustLib.dispose();
    }
  });
}
