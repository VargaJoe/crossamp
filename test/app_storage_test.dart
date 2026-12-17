import 'dart:io';

import 'package:cross_amp/services/app_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Linux always uses the application ID under an absolute XDG root', () {
    expect(linuxPlayerDirectory({'XDG_DATA_HOME': '/data path'}).path,
        '/data path/app.crossamp.player');
    for (final data in ['', 'relative']) {
      expect(
          linuxPlayerDirectory({'XDG_DATA_HOME': data, 'HOME': '/user'}).path,
          '/user/.local/share/app.crossamp.player');
    }
    expect(() => linuxPlayerDirectory({'HOME': '.'}),
        throwsA(isA<FileSystemException>()));
  });

  test('explicit profile requires one absolute Windows folder and fails closed',
      () {
    // This parser test always uses Windows syntax, including on Linux hosts.
    const root = r'C:\CrossAmp Test\profile';
    expect(explicitPlayerDirectory([], windows: true), isNull);
    expect(explicitPlayerDirectory(['--data-dir=$root'], windows: true)?.path,
        root);
    for (final arguments in [
      ['--data-dir'],
      ['--data-dir='],
      ['--data-dir=relative'],
      [r'--data-dir=\profile'],
      ['--data-dir=/profile'],
      ['--data-dir=C:relative'],
      ['--data-dir=$root', '--data-dir=$root']
    ]) {
      expect(() => explicitPlayerDirectory(arguments, windows: true),
          throwsFormatException);
    }
    expect(() => explicitPlayerDirectory(['--data-dir=$root'], windows: false),
        throwsFormatException);
  });
  test('metadata upgrade retains managed imports at legacy paths', () async {
    final root = await Directory.systemTemp.createTemp('crossamp-storage-');
    addTearDown(() => root.delete(recursive: true));
    final legacy = await Directory('${root.path}/old').create();
    final current = Directory('${root.path}/new');
    final media = File('${legacy.path}/managed.wav');
    await media.writeAsBytes([1, 2, 3]);
    await File('${legacy.path}/player.json')
        .writeAsString('{"path":"managed.wav"}');
    expect((await playerSupportDirectory(current, legacyWindows: legacy)).path,
        legacy.path);
    expect(await media.readAsBytes(), [1, 2, 3]);
    expect(await current.exists(), isFalse);
    await current.create();
    await File('${current.path}/player.json').writeAsString('{}');
    expect((await playerSupportDirectory(current, legacyWindows: legacy)).path,
        current.path);
    expect(await media.exists(), isTrue);
  });
}
