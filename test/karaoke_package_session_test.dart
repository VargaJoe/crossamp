// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cross_amp/services/device_catalog.dart';
import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/package_session.dart';
import 'package:cross_amp/services/karaoke/portable_package.dart';
import 'package:cross_amp/services/karaoke/whisper_draft.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/package_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _pcm(int n) {
  final data = ByteData(44 + 4 * n);
  void tag(int i, String v) => data.buffer.asUint8List().setAll(i, v.codeUnits);
  void u16(int i, int v) => data.setUint16(i, v, Endian.little);
  void u32(int i, int v) => data.setUint32(i, v, Endian.little);
  tag(0, 'RIFF');
  u32(4, 36 + n * 4);
  tag(8, 'WAVEfmt ');
  u32(16, 16);
  u16(20, 1);
  u16(22, 2);
  u32(24, 48000);
  u32(28, 192000);
  u16(32, 4);
  u16(34, 16);
  tag(36, 'data');
  u32(40, n * 4);
  for (int i = 0; i < n; i++) {
    u16(44 + 4 * i, i % 128 < 64 ? 800 : 0);
    u16(46 + 4 * i, i % 128 < 64 ? 400 : 0);
  }
  return data.buffer.asUint8List();
}

void main() {
  late Directory dir;
  late File wav, archive;
  late PackageSelection selection;
  late PackageSession session;
  late List<PortableSong> installed;
  double? gain;
  final ffmpeg = File(Platform.environment['CROSSAMP_FFMPEG_PATH'] ??
          'build/windows/x64/runner/Release/ffmpeg.exe')
      .absolute;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('crossamp-k4-');
    wav = await File('${dir.path}/test.wav').writeAsBytes(_pcm(48000));
    archive = File('${dir.path}/fixture.crossamp-karaoke.zip');
    installed = [];
    selection = (
      id: 'test',
      path: wav.path,
      title: 'Fixture',
      durationMs: 1000,
      lyrics: '[00:00.100]Test'
    );
    session = PackageSession(
        root: Directory('${dir.path}/karaoke'),
        changed: () {},
        allowed: () => true,
        ffmpeg: ffmpeg.path,
        chooseFile: (_) async => archive,
        chooseOutput: (_) async => archive.path,
        setGuide: (path, g) async {
          gain = g;
        },
        activate: (song) async {
          installed.add(song);
        });
  });
  tearDown(() async {
    await session.close();
    await dir.delete(recursive: true);
  });

  test(
      'review is explicit, imported lyrics win and an approved package reopens offline',
      () async {
    await session.open();
    await session.run('prepare', {'id': 'test', 'mode': 'manual'}, selection);
    final state = session.snapshot(selection);
    expect(state['error'], isNull);
    final draft = state['review'] as Map;
    expect(draft['lyrics'], selection.lyrics);
    expect(await archive.exists(), false);
    await session.run('save', {'job': 'stale'}, selection);
    expect(await archive.exists(), false);
    await session.run(
        'save',
        {
          'job': draft['id'],
          'title': 'Fixture',
          'lyrics': '[00:02.500]outside'
        },
        selection);
    expect(session.snapshot(selection)['error'], isNotNull);
    expect(await archive.exists(), false);
    await session.run(
        'save',
        {
          'job': draft['id'],
          'title': 'Fixture',
          'lyrics': '[00:00.100]Approved'
        },
        selection);
    expect(session.snapshot(selection)['error'], isNull);
    expect(await archive.exists(), true);
    expect(await wav.readAsBytes(), _pcm(48000));
    await session.run('open', {}, null);
    expect(session.snapshot(null)['error'], isNull);
    expect(installed.single.lyrics, '[00:00.100]Approved');
    expect(installed.single.guide, isNull);
    await archive.delete();
    await session.close();
    await session.open();
    final list = session.snapshot(null)['songs'] as List;
    expect(list.single['title'], 'Fixture');
    await session.run('select', {'id': list.single['id']}, null);
    expect(installed.length, 2);
    expect(installed.first.backing.path, installed.last.backing.path);
  }, skip: !ffmpeg.existsSync());

  test(
      'package identity isolates edits and guide commands are scoped to this selection',
      () async {
    await PortablePackage.write(
        output: archive,
        backing: wav,
        guide: wav,
        title: 'Pair',
        provenance: 'manual');
    await session.run('open', {}, null);
    expect(session.snapshot(null)['error'], isNull);
    final song = installed.single;
    final path = song.backing.path;
    expect(DeviceCatalog.localAudio(path), false);
    final sel = (
      id: 'first',
      path: path,
      title: song.title,
      durationMs: 1000,
      lyrics: null
    );
    expect(session.snapshot(sel)['guide'], 0.0);
    await session.run('guide', {'id': 'old', 'gain': 0.9}, sel);
    expect(gain, isNull);
    await session.run('guide', {'id': 'first', 'gain': 0.35}, sel);
    expect(gain, 0.35);
    await session.run('open', {}, null);
    final repo = KaraokeRepository(Directory('${dir.path}/karaoke'));
    await repo.importLyrics(path, utf8.encode('First'), 'first.txt');
    await repo.importLyrics(
        installed.last.backing.path, utf8.encode('Second'), 'second.txt');
    expect((await repo.lookup(path))!.sheet.originalText, 'First');
    expect(await repo.lookup(wav.path), isNull);
  });

  test(
      'transcription excludes uncertain or non-verbal lines and invalid timing',
      () {
    Map line(int ms, String text, double score) => {
          'offsets': {'from': ms},
          'text': text,
          'tokens': [
            {'text': text, 'p': score}
          ]
        };
    final result = WhisperDraft.align([
      line(50, '[silence]', 1),
      line(80, 'test', 0.8),
      line(60, 'late', 1),
      line(150, 'missing', 0.1),
      line(350, 'outside', 1)
    ], 300);
    expect(result.text, '[00:00.080]test');
    expect(result.uncertain, 1);
  });

  for (final windows in [false, true]) {
    testWidgets('package panel at narrow width, windows=$windows',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final calls = <String>[];
      Future<void> show(Map<String, dynamic> extra) async {
        await tester.pumpWidget(MaterialApp(
            home: CrossAmpFeatureScope(
                mobile: !windows,
                child: Scaffold(
                    body: ListView(children: [
                  PackageControls(
                      state: {'windows': windows, 'canCreate': true, ...extra},
                      selected: 'file',
                      busy: false,
                      position: 250,
                      play: () async {},
                      send: (op, args) async {
                        calls.add(op);
                      })
                ])))));
        await tester.pumpAndSettle();
      }

      await show({});
      expect(find.text('Create karaoke version…'),
          windows ? findsOneWidget : findsNothing);
      expect(find.byType(Slider), findsNothing);
      await tester.tap(find.text('Open karaoke package…'));
      expect(calls, ['open']);
      await show({'guide': 0.0});
      expect(find.byType(Slider), findsOneWidget);
      await show(
          {'phase': 'Preparing stems', 'canCancel': true, 'progress': 0.25});
      await tester.tap(find.text('Cancel job'));
      expect(calls.last, 'cancel');
      if (windows) {
        await show({
          'review': {
            'id': 'job',
            'title': 'Example',
            'lyrics': '[00:00.000]First',
            'guide': true,
            'durationMs': 1000,
            'bytes': 1000,
            'selected': true
          }
        });
        expect(find.text('First'), findsOneWidget);
        expect(find.text('Include guide vocal'), findsOneWidget);
        expect(find.text('Install offline transcription…'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
