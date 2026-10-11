import 'dart:io';

import 'package:cross_amp/services/app_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
