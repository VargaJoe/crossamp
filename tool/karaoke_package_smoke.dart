// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:io';
import 'dart:math' as math;
import 'package:cross_amp/services/karaoke/package_session.dart';
import 'package:cross_amp/services/karaoke/portable_package.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:cross_amp/src/rust/frb_generated.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a shareable synthetic demo. Never opens an existing song or a mic.
Uint8List _pulse(int seconds) {
  final frames = 48000 * seconds;
  final wav = ByteData(44 + frames * 4);
  void tag(int i, String v) => wav.buffer.asUint8List().setAll(i, v.codeUnits);
  void u16(int i, int v) => wav.setUint16(i, v, Endian.little);
  void u32(int i, int v) => wav.setUint32(i, v, Endian.little);
  tag(0, 'RIFF');
  u32(4, 36 + 4 * frames);
  tag(8, 'WAVEfmt ');
  u32(16, 16);
  u16(20, 1);
  u16(22, 2);
  u32(24, 48000);
  u32(28, 192000);
  u16(32, 4);
  u16(34, 16);
  tag(36, 'data');
  u32(40, frames * 4);
  for (var i = 0; i < frames; i++) {
    final t = i / 48000, phase = t % 2;
    final env = math.min(1.0, math.min(phase, 2 - phase) * 25);
    final mid = phase < 1 ? 0 : env * 1350 * math.sin(2 * math.pi * 660 * t);
    final side = env * 720 * math.sin(2 * math.pi * 220 * t);
    wav.setInt16(44 + 4 * i, (mid + side).round(), Endian.little);
    wav.setInt16(46 + 4 * i, (mid - side).round(), Endian.little);
  }
  return wav.buffer.asUint8List();
}

void main() {
  test('Windows preparation, archive, installed decoder and live guide',
      () async {
    final root =
        Directory(Platform.environment['CROSSAMP_PACKAGE_TEST']!).absolute;
    final windows =
        Directory(Platform.environment['CROSSAMP_PACKAGE_WINDOWS']!).absolute;
    final zip = File('${root.path}/Proba.crossamp-karaoke.zip');
    await root.create(recursive: true);
    final work = await root.createTemp('run-');
    final source =
        await File('${work.path}/fixture.wav').writeAsBytes(_pulse(60));
    final selection = (
      id: 'fixture',
      path: source.path,
      title: 'K4 • Hangpróba',
      durationMs: 60000,
      lyrics: List.generate(
              60,
              (i) =>
                  '[00:${i.toString().padLeft(2, '0')}.000]${i.isEven ? 'Kíséret' : 'Kíséret + vezető hang'}')
          .join('\n')
    );
    PortableSong? opened;
    final session = PackageSession(
        root: Directory('${work.path}/karaoke'),
        changed: () {},
        allowed: () => true,
        ffmpeg: '${windows.path}/ffmpeg.exe',
        chooseFile: (_) async => zip,
        chooseOutput: (_) async => zip.path,
        activate: (s) async {
          opened = s;
        });
    try {
      if (!await zip.exists()) {
        await session.run(
            'prepare', {'mode': 'center', 'id': 'fixture'}, selection);
        final state = session.snapshot(selection);
        expect(state['error'], isNull);
        final draft = state['review'] as Map;
        expect(draft['guide'], true);
        await session.run(
            'save',
            {
              'job': draft['id'],
              'includeGuide': true,
              'title': draft['title'],
              'lyrics': draft['lyrics']
            },
            selection);
        expect(session.snapshot(selection)['error'], isNull);
      }
      await session.run('open', {}, null);
      expect(session.snapshot(null)['error'], isNull);
      final song = opened!;
      expect(song.frames, 60 * 48000);
      expect(song.guide, isNotNull);
      expect(song.lyrics, contains('vezető hang'));
      if (Platform.environment['CROSSAMP_PACKAGE_PLAY'] == '1') {
        await RustLib.init(
            externalLibrary:
                ExternalLibrary.open('${windows.path}/rust_lib_cross_amp.dll'));
        try {
          final path = song.backing.path;
          await native.playerSetVolume(volume: 0);
          await native
              .playerSetQueue(paths: [path], shuffle: false, repeat: false);
          await native.playerLoad(path: path);
          await native.playerSetKaraoke(active: true);
          await native.playerPlay();
          await Future<void>.delayed(const Duration(milliseconds: 500));
          final before = await native.playerSnapshot();
          expect(before.positionMs.toInt(), greaterThan(0));
          await native.karaokeGuide(path: path, gain: 0.75);
          final after = await native.playerSnapshot();
          expect(after.path, path);
          expect(after.sourceGeneration, before.sourceGeneration);
          expect(after.status, 'playing');
          await native.playerPause();
          final seek = await native.playerSeek(positionMs: BigInt.from(3200));
          expect(seek.positionMs.toInt(), closeTo(3200, 10));
          await native.karaokeGuide(path: path, gain: 0);
        } finally {
          await native.playerStop();
          RustLib.dispose();
        }
      }
    } finally {
      await session.close();
      await work.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
