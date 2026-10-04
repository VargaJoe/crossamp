import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/playlist_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const codec = PlaylistCodec();
  const windowsPlaylist = r'C:\Lists\Joe.m3u8';
  List<TrackItem> readText(String text, {String path = windowsPlaylist}) =>
      codec.decode(utf8.encode(text), sourcePath: path);
  File fixture(String name) =>
      File(p.join('test', 'fixtures', 'playlists', name));

  test('UTF8 mixed fixture preserves Hungarian titles, duplicates and kinds',
      () async {
    final file = fixture('joe-mixed.m3u8');
    final items = await codec.read(file);
    expect(items, hasLength(5));
    expect(items.map((item) => item.source.kind), [
      SourceKind.localFile,
      SourceKind.httpMedia,
      SourceKind.liveStream,
      SourceKind.liveStream,
      SourceKind.localFile,
    ]);
    expect(
        items.first.locator,
        p.normalize(p.join(
            file.absolute.parent.path, '..', 'Zene', 'Ősz és nyár.mp3')));
    expect(items.first.title, 'Árvíztűrő tükörfúrógép');
    expect(items.first.durationMs, 123456);
    expect(items.last.toJson(), items.first.toJson());
    expect(items[1].durationMs, 0);
    expect(items[2].durationMs, 0);
    expect(items[3].locator, 'https://example.test/station/index.m3u8');
  });

  test('PLS fixture follows entry numbers, not key appearance order', () async {
    final items = await codec.read(fixture('joe-mixed.pls'));
    expect(items.map((item) => item.title),
        ['Árvíztűrő tükörfúrógép', 'Unknown finite media', 'Joe rádiója']);
    expect(items.map((item) => item.source.kind), SourceKind.values);
    expect(items.map((item) => item.durationMs), [123000, 0, 0]);
  });

  test(
      'Windows relative, root relative, cross-drive, UNC and file URI paths resolve',
      () {
    final items = readText(
      'music\\song.mp3\n'
      '..\\Music\\ö.mp3\n'
      '\\Music\\root.mp3\n'
      'D:\\Elsewhere\\other.flac\n'
      '\\\\server\\share\\audio.wav\n'
      'file:///C:/Music/%C5%91.mp3\n',
    );
    expect(items.map((item) => item.locator), [
      r'C:\Lists\music\song.mp3',
      r'C:\Music\ö.mp3',
      r'C:\Music\root.mp3',
      r'D:\Elsewhere\other.flac',
      r'\\server\share\audio.wav',
      r'C:\Music\ő.mp3',
    ]);
    expect(() => readText('C:relative.mp3\n'), throwsFormatException);
    expect(
        readText('\\Music\\root.mp3\n', path: r'\\server\share\Lists\Joe.m3u8')
            .single
            .locator,
        r'\\server\share\Music\root.mp3');
    expect(() => readText('file:///C:/song.mp3?secret=1\n'),
        throwsFormatException);
  });

  test('plain M3U accepts comments and blank lines without metadata', () {
    final items = readText('# comment\r\n\r\nC:\\Music\\Song.mp3\r\n',
        path: r'C:\Lists\Joe.M3U');
    expect(items.single.title, 'Song');
    expect(items.single.source.kind, SourceKind.localFile);
    expect(items.single.durationMs, 0);
    expect(readText('#EXTM3U\n# empty list\n'), isEmpty);
    expect(readText(''), isEmpty);
  });

  test(
      'UTF8 BOM works for all formats and fails invalid UTF8 without ANSI fallback',
      () {
    for (final extension in ['m3u', 'm3u8', 'pls']) {
      final text = extension == 'pls'
          ? '[playlist]\nFile1=C:\\ő.mp3\nNumberOfEntries=1\nVersion=2\n'
          : 'C:\\ő.mp3\n';
      expect(
          codec
              .decode([0xef, 0xbb, 0xbf, ...utf8.encode(text)],
                  sourcePath: 'C:\\Joe.$extension')
              .single
              .locator,
          r'C:\ő.mp3');
      expect(
          () => codec.decode([0xef, 0xbb, 0xbf, 0xff],
              sourcePath: 'C:\\Joe.$extension'),
          throwsFormatException);
    }
    expect(() => codec.decode([0xff], sourcePath: windowsPlaylist),
        throwsFormatException);
    expect(() => codec.decode([0xff, 0xfe, 0x61, 0], sourcePath: r'C:\Joe.m3u'),
        throwsFormatException);
  });

  test(
      'legacy CP1250 fixture decodes Hungarian accents instead of replacement characters',
      () async {
    final items = await codec.read(fixture('joe-legacy-cp1250.m3u'));
    expect(items.single.title, 'Árvíztűrő tükörfúrógép');
    expect(items.single.locator, r'C:\Zene\Ősz és nyár.mp3');
    expect(items.single.durationMs, 123000);
  });

  test(
      'explicit CP1252 fallback supports western characters; UTF8 has priority',
      () {
    final bytes = [
      ...ascii.encode('#EXTM3U\n#EXTINF:1,S'),
      0x9c,
      ...ascii.encode('ur\nC:\\music.mp3\n')
    ];
    final items = codec.decode(bytes,
        sourcePath: r'C:\Joe.m3u',
        legacyEncoding: PlaylistLegacyEncoding.windows1252);
    expect(items.single.title, 'Sœur');
    expect(
        codec
            .decode(utf8.encode('#EXTINF:1,Ősz\nC:\\music.mp3\n'),
                sourcePath: r'C:\Joe.m3u',
                legacyEncoding: PlaylistLegacyEncoding.windows1252)
            .single
            .title,
        'Ősz');
    expect(() => codec.decode([0x81], sourcePath: r'C:\Joe.m3u'),
        throwsFormatException);
  });

  test(
      'negative, zero and missing durations classify remote media consistently',
      () {
    final items = readText(
      '#EXTINF:-1,Radio\nhttps://example.test/radio.mp3\n'
      '#EXTINF:0,Finite unknown\nhttps://example.test/download\n'
      '#EXTINF:2.5,Finite\nhttps://example.test/opaque\n'
      'https://example.test/audio.FLAC?download=1\n'
      'https://example.test/radio\n'
      'icy://example.test:8000/channel\n',
    );
    expect(items.map((item) => item.source.kind), [
      SourceKind.liveStream,
      SourceKind.httpMedia,
      SourceKind.httpMedia,
      SourceKind.httpMedia,
      SourceKind.liveStream,
      SourceKind.liveStream
    ]);
    expect(items[2].durationMs, 2500);
    expect(items.last.locator, 'http://example.test:8000/channel');
  });

  test(
      'malformed URLs reject the complete document including earlier valid entries',
      () {
    for (final url in [
      'https://user:password@example.test/audio',
      'https://example.test/audio#fragment',
      'https://example.test/a b',
      'https:///missing-host',
      'https://example.test:70000/audio',
      'https://example.test/%0d%0aInjected',
      'ftp://example.test/audio.mp3',
      'crossamp-live:https://example.test/audio',
    ]) {
      expect(() => readText('C:\\valid.mp3\n$url\n'), throwsFormatException,
          reason: url);
    }
  });

  test('HLS media and master manifests reject with Add stream advice',
      () async {
    await expectLater(
        codec.read(fixture('live-hls.m3u8')),
        throwsA(isA<FormatException>().having(
            (error) => error.message, 'message', contains('Add stream'))));
    expect(
        () => readText(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=128000\nvariant.m3u8\n'),
        throwsA(isA<FormatException>()
            .having((error) => error.message, 'message', contains('HLS'))));
    // M3U8 is also an ordinary Unicode playlist format when HLS tags are absent.
    expect(
        readText('#EXTM3U\n#EXTINF:10,Music\nC:\\music.mp3\n')
            .single
            .source
            .kind,
        SourceKind.localFile);
  });

  test('nested local documents reject while an HLS URL remains one live item',
      () {
    for (final path in [
      'other.m3u',
      'other.M3U8',
      'other.pls',
      'https://example.test/other.pls',
      'https://example.test/other.m3u'
    ]) {
      expect(() => readText('$path\n'), throwsFormatException);
    }
    expect(readText('https://example.test/live.m3u8\n').single.source.kind,
        SourceKind.liveStream);
  });

  test('malformed metadata and dangling EXTINF fail without skipping entries',
      () {
    for (final text in [
      '#EXTINF:nope,Title\nC:\\song.mp3\n',
      '#EXTINF:Infinity,Title\nC:\\song.mp3\n',
      '#EXTINF:9999999999999999999,Title\nC:\\song.mp3\n',
      '#EXTINF:2\nC:\\song.mp3\n',
      '#EXTINF:2,Title\n',
      '#EXTINF:2,One\n#EXTINF:3,Two\nC:\\song.mp3\n',
      'C:\\valid.mp3\nC:\\bad\x00.mp3\n',
    ]) {
      expect(() => readText(text), throwsFormatException, reason: text);
    }
  });

  test(
      'PLS rejects count mismatch, orphan fields, gaps, duplicates and invalid lengths',
      () {
    for (final content in [
      'File1=C:\\song.mp3\n',
      '[playlist]\nFile1=C:\\song.mp3\nNumberOfEntries=2\n',
      '[playlist]\nTitle1=Orphan\nNumberOfEntries=1\n',
      '[playlist]\nFile2=C:\\song.mp3\n',
      '[playlist]\nFile1=C:\\one.mp3\nFILE1=C:\\two.mp3\n',
      '[playlist]\nFile1=C:\\one.mp3\nFile01=C:\\two.mp3\n',
      '[playlist]\nFile0=C:\\song.mp3\n',
      '[playlist]\nFile1=\nNumberOfEntries=1\n',
      '[playlist]\nFile1=C:\\song.mp3\nLength1=not-seconds\n',
      '[playlist]\nFile1=C:\\song.mp3\nVersion=3\n',
      '[playlist]\nFile1=C:\\song.mp3\n[other]\n',
    ]) {
      expect(() => readText(content, path: r'C:\Lists\Joe.pls'),
          throwsFormatException,
          reason: content);
    }
  });

  test(
      'PLS tolerates optional vendor fields and retains duplicate file entries',
      () {
    final items = readText(
        '[PLAYLIST]\n; note\nFile1=C:\\song.mp3\nFile2=C:\\song.mp3\nX-Vendor=hello\nNumberOfEntries=2\n',
        path: r'C:\Lists\Joe.pls');
    expect(items, hasLength(2));
    expect(items[0].locator, items[1].locator);
    expect(
        readText('[playlist]\nNumberOfEntries=0\nVersion=2\n',
            path: r'C:\Lists\Joe.pls'),
        isEmpty);
  });

  test(
      'all formats round trip mixed queue, titles, duplicates and source kinds',
      () {
    final items = [
      const TrackItem(r'C:\Lists\music\ő.mp3', 'Ősz, nyár', 120000),
      TrackItem.fromSource(
          MediaSource.remote('https://example.test/download?id=1',
              kind: SourceKind.httpMedia),
          'Unknown finite',
          0),
      TrackItem.fromSource(MediaSource.remote('https://example.test/radio.mp3'),
          'Joe rádiója', 900000),
      const TrackItem(r'C:\Lists\music\ő.mp3', 'Ősz, nyár', 120000),
      const TrackItem(r'D:\Other\song.flac', 'Other', 30000),
      const TrackItem(r'\\server\share\song.mp3', 'Network', 5000),
    ];
    for (final extension in ['m3u', 'm3u8', 'pls']) {
      final path = 'C:\\Lists\\Joe.$extension';
      final bytes = codec.encode(items, destinationPath: path);
      final output = latin1.decode(bytes);
      expect(output, isNot(contains('crossamp-http:')));
      expect(output, isNot(contains('crossamp-live:')));
      expect(output, contains('music\\'));
      final restored = codec.decode(bytes, sourcePath: path);
      expect(restored.map((item) => item.locator),
          items.map((item) => item.locator));
      expect(
          restored.map((item) => item.title), items.map((item) => item.title));
      expect(restored.map((item) => item.source.kind),
          items.map((item) => item.source.kind));
      expect(restored.map((item) => item.durationMs),
          [120000, 0, 0, 120000, 30000, 5000]);
    }
  });

  test('all exports round to whole seconds for classic Winamp interoperability',
      () {
    final tracks = [
      const TrackItem(r'C:\Lists\song.mp3', ' fractional title ', 123456)
    ];
    final m3u = codec.decode(
        codec.encode(tracks, destinationPath: windowsPlaylist),
        sourcePath: windowsPlaylist);
    expect(m3u.single.durationMs, 123000);
    expect(m3u.single.title, ' fractional title ');
    final plsPath = r'C:\Lists\Joe.pls';
    final pls = codec.decode(codec.encode(tracks, destinationPath: plsPath),
        sourcePath: plsPath);
    expect(pls.single.durationMs, 123000);
    expect(pls.single.title, ' fractional title ');
  });

  test('legacy exports preserve ANSI accents and reject unsupported characters',
      () {
    for (final extension in ['m3u', 'pls']) {
      final path = 'C:\\Lists\\Joe.$extension';
      final hungarian = [
        const TrackItem(r'C:\Lists\ő.mp3', 'Árvíztűrő tükörfúrógép')
      ];
      final bytes = codec.encode(hungarian, destinationPath: path);
      expect(bytes.take(3), isNot([0xef, 0xbb, 0xbf]));
      expect(() => utf8.decode(bytes), throwsFormatException);
      expect(codec.decode(bytes, sourcePath: path).single.title,
          hungarian.single.title);
      final western = [const TrackItem(r'C:\Lists\song.mp3', 'Sœur')];
      final westernBytes = codec.encode(western,
          destinationPath: path,
          legacyEncoding: PlaylistLegacyEncoding.windows1252);
      expect(
          codec
              .decode(westernBytes,
                  sourcePath: path,
                  legacyEncoding: PlaylistLegacyEncoding.windows1252)
              .single
              .title,
          'Sœur');
      expect(
          () => codec.encode([const TrackItem(r'C:\song.mp3', '音楽 🎵')],
              destinationPath: path),
          throwsA(isA<FormatException>().having(
              (error) => error.message, 'message', contains('Save as M3U8'))));
    }
    final unicode = [const TrackItem(r'C:\Lists\音楽.mp3', '音楽 🎵')];
    final bytes = codec.encode(unicode, destinationPath: windowsPlaylist);
    expect(bytes.take(3), [0xef, 0xbb, 0xbf]);
    expect(codec.decode(bytes, sourcePath: windowsPlaylist).single.title,
        unicode.single.title);
  });

  test('local hash-prefixed filename is exported as a path, not a comment', () {
    final items = [const TrackItem(r'C:\Lists\#music.mp3', 'Hash', 5000)];
    final restored = codec.decode(
        codec.encode(items, destinationPath: windowsPlaylist),
        sourcePath: windowsPlaylist);
    expect(restored.single.locator, items.single.locator);
    final spaced = [const TrackItem(r'C:\Lists\ leading space.mp3', 'Space')];
    expect(
        codec
            .decode(codec.encode(spaced, destinationPath: windowsPlaylist),
                sourcePath: windowsPlaylist)
            .single
            .locator,
        spaced.single.locator);
  });

  test('export rejects newline injection, empty paths and nested documents',
      () {
    for (final item in [
      const TrackItem(r'C:\valid.mp3', 'Title\nhttps://example.test/injected'),
      const TrackItem('C:\\bad\r\nFile2=injected.mp3', 'Title'),
      const TrackItem('', 'Empty'),
      const TrackItem('relative.mp3', 'Relative'),
      const TrackItem(r'C:\other.m3u', 'Nested'),
      const TrackItem(r'C:\song.mp3', 'Control\x00'),
    ]) {
      expect(() => codec.encode([item], destinationPath: windowsPlaylist),
          throwsFormatException);
    }
  });

  test('bounded bytes and entry counts apply to both read and encode',
      () async {
    const bounded = PlaylistCodec(maxFileBytes: 64, maxEntries: 2);
    expect(
        () => bounded.decode(List.filled(65, 65), sourcePath: windowsPlaylist),
        throwsFormatException);
    expect(
        () => bounded.decode(utf8.encode('a.mp3\nb.mp3\nc.mp3\n'),
            sourcePath: windowsPlaylist),
        throwsFormatException);
    expect(
        () => bounded.decode(utf8.encode('[playlist]\nNumberOfEntries=3\n'),
            sourcePath: r'C:\Joe.pls'),
        throwsFormatException);
    expect(
        () => bounded.encode(
            List.filled(3, const TrackItem(r'C:\song.mp3', 'Title')),
            destinationPath: windowsPlaylist),
        throwsFormatException);
    expect(
        () => bounded.encode([TrackItem(r'C:\song.mp3', 'ő' * 40)],
            destinationPath: windowsPlaylist),
        throwsFormatException);
    final directory = await Directory.systemTemp.createTemp('crossamp-codec-');
    try {
      final file = await File(p.join(directory.path, 'too-big.m3u8'))
          .writeAsBytes(List.filled(65, 65));
      await expectLater(bounded.read(file), throwsFormatException);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test(
      'unknown extension rejects explicitly; reading missing file remains an IO error',
      () async {
    expect(
        () => readText('song.mp3', path: r'C:\Joe.txt'), throwsFormatException);
    expect(() => codec.encode([], destinationPath: r'C:\Joe.txt'),
        throwsFormatException);
    expect(() => codec.decode([300], sourcePath: windowsPlaylist),
        throwsFormatException);
    await expectLater(
        codec.read(File('test/fixtures/playlists/does-not-exist.m3u8')),
        throwsA(isA<FileSystemException>()));
  });
}
