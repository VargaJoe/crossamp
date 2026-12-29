// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/lyric_draft.dart';
import 'package:cross_amp/services/karaoke/lyrics.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/karaoke/lyric_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'karaoke_session_test.dart' show KaraokeBackend;

LyricSheet parse(String source) => LyricSheet.parse(utf8.encode(source));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('offsets, duplicates, breaks and unchanged word stamps round-trip', () {
    final original = parse('[offset:1500]\n[ti:Test]\n'
        '[00:01]<00:01>First <00:01.2>line<00:01.4>\n'
        '[00:03][00:03]Again\n[00:04]\n');
    final draft = LyricDraft(original);
    draft.lines[1] = draft.lines[1].edit('Once', 1500);
    draft.lines.insert(1, const DraftLine('Inserted', 1000));
    final saved = parse(draft.encode(export: true));
    expect(saved.metadata['ti'], 'Test');
    expect(saved.cues.map((cue) => cue.timeMs), [-500, 1000, 1500, 1500, 2500]);
    expect(saved.cues.map((cue) => cue.text),
        ['First line', 'Inserted', 'Once', 'Again', '']);
    expect(saved.cues.first.words.last.endMs, -100);
    final overlap = LyricDraft(original)
      ..lines.insert(1, const DraftLine('Overlapping entry', -200));
    final plain = overlap.encode(export: true);
    expect(plain, isNot(contains('<')));
    expect(parse(plain).warnings, isEmpty);
    draft.lines[0] = draft.lines[0].edit('Revision', 0);
    expect(parse(draft.encode(export: true)).cues.first.words, isEmpty);
    expect(original.cues.first.words, hasLength(2));
  });

  test(
      'partial work reopens, export requires every line, tags cannot alter timestamps',
      () {
    final draft = LyricDraft(parse('\ufeffFirst\r\nLast'));
    draft.lines[0] = draft.lines[0].edit('First', 987);
    expect(() => draft.encode(export: true), throwsFormatException);
    final resumed = LyricDraft(parse(draft.encode(export: false)));
    expect(resumed.lines.first.timeMs, 987);
    expect(resumed.lines.last.text, 'Last');
    resumed.lines[1] = const DraftLine('[offset:40]Last', 2000);
    expect(() => resumed.encode(export: true), throwsFormatException);
    resumed.lines[1] = const DraftLine('bad\nline', 2000);
    expect(() => resumed.encode(export: true), throwsFormatException);
    resumed.lines[1] = DraftLine('á' * 8192, 2000);
    expect(() => resumed.encode(export: true), throwsFormatException);
  });

  test('desktop export reserves a new LRC without overwriting existing bytes',
      () async {
    final folder =
        await Directory.systemTemp.createTemp('crossamp-lrc-export-');
    addTearDown(() => folder.delete(recursive: true));
    final destination = '${folder.path}/copy';
    const text = '[00:00.001]Próba\n';
    await writeNewLrc(destination, text);
    await expectLater(writeNewLrc('$destination.lrc', 'replacement'),
        throwsA(isA<FileSystemException>()));
    expect(await File('$destination.lrc').readAsBytes(), utf8.encode(text));
  });

  test(
      'owner stamps actual playback without prior lyrics and rejects changed sources and stale revisions',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-lyric-owner-');
    final recording =
        await File('${directory.path}/source.wav').writeAsString('recording');
    final repository = KaraokeRepository(directory);
    final backend = KaraokeBackend();
    final player = PlayerController(
        backend: backend,
        storage: File('${directory.path}/player.json'),
        poll: false);
    final session = PlayerSession(
        kind: 'main',
        window: null,
        rootId: 'main',
        owner: player,
        karaokeRepository: repository);
    addTearDown(() async {
      await session.closeAll();
      await player.save();
      session.dispose();
      player.dispose();
      await directory.delete(recursive: true);
    });
    await session.start();
    await player.addFiles([recording.path], autoplay: false);
    await session.showAuxiliary('karaoke');
    final id = session.karaokeSnapshot['selectedId'] as String;
    await expectLater(session.lyricStamp(id), throwsStateError);
    await session.karaokeAction('editorPlayPause', {'trackId': id});
    backend.update(positionMs: 2345);
    expect(await session.lyricStamp(id), 2345);
    // The operator may still be showing the previous local snapshot when the
    // owner switches to controlling a different queue.
    session.data['remoteName'] = 'Other player';
    await expectLater(session.lyricStamp(id), throwsStateError);
    backend.calls.clear();
    await session.karaokeAction('editorPlayPause', {'trackId': id});
    await session.command('playPause', {'_karaokeTransport': true});
    await session.karaokeAction('next', {});
    expect(backend.calls, isEmpty);
    expect(player.playback.status, 'playing');
    session.data.remove('remoteName');
    final gate = backend.snapshotGate = Completer<Playback>();
    final pending = session.lyricStamp(id);
    gate.complete(Playback(path: id, status: 'playing', sourceGeneration: 32));
    await expectLater(pending, throwsStateError);
    backend.snapshotGate = null;
    const original = '[00:02.345]Draft\n';
    await session.saveLyricDraft(id, original,
        recordingId: null, assetId: null);
    final song = (await repository.lookup(recording.path))!;
    await repository.setDelay(song.recordingId, 250);
    const edited = '[00:03.100]Revised\n';
    await session.saveLyricDraft(id, edited,
        recordingId: song.recordingId, assetId: song.assetId);
    await expectLater(
        session.saveLyricDraft(id, original,
            recordingId: song.recordingId, assetId: song.assetId),
        throwsStateError);
    final restored =
        (await KaraokeRepository(directory).lookup(recording.path))!;
    expect(restored.sheet.originalText, edited);
    expect(restored.delayMs, 250);
    expect(await recording.readAsString(), 'recording');
    final assets = Directory('${directory.path}/karaoke-v1/assets');
    expect(await assets.list().where((item) => item is File).length, 2);
  });

  testWidgets(
      'phone editor inserts, corrects, deletes, stamps and exports independently of saving',
      (tester) async {
    tester.view.physicalSize = const Size(340, 580);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final draft = LyricDraft(parse('First\nLast'));
    var ms = 100;
    String? exported, saved;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => LyricEditorDialog(
                          trackTitle: 'Selection',
                          draft: draft,
                          onPlayPause: () async {},
                          onStamp: () async => ms += 500,
                          onSave: (text) async {
                            saved = text;
                          },
                          onExport: (text) async {
                            exported = text;
                            return true;
                          }),
                    ),
                child: const Text('Open')))));
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Open'));
    await tap(find.byTooltip('Add line'));
    await tester.enterText(find.byType(TextField).first, 'Middle');
    await tap(find.text('Apply'));
    expect(draft.lines[1].text, 'Middle');
    await tap(find.byTooltip('Edit line 2'));
    await tester.enterText(find.byType(TextField).first, 'Corrected');
    await tap(find.text('Apply'));
    expect(draft.lines[1].text, 'Corrected');
    await tap(find.text('Last'));
    await tap(find.byTooltip('Line actions'));
    await tap(find.text('Delete line'));
    await tap(find.text('Delete'));
    await tap(find.text('First'));
    await tap(find.text('Stamp & next'));
    await tap(find.text('Stamp & next'));
    expect(draft.lines.map((line) => line.timeMs), [600, 1100]);
    await tap(find.text('Export new LRC…'));
    expect(exported, '[00:00.600]First\n[00:01.100]Corrected\n');
    expect(saved, isNull);
    await tap(find.text('Save in app'));
    expect(saved, exported);
    expect(find.byType(LyricEditorDialog), findsNothing);
  });
}
