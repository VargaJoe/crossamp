import 'dart:io';

import 'package:path/path.dart' as p;

/// Keep existing Windows state and managed imports at their original paths when
/// the executable's product/company metadata changes. No files are moved.
Future<Directory> playerSupportDirectory(Directory current,
    {Directory? legacyWindows}) async {
  if (await File(p.join(current.path, 'player.json')).exists()) return current;
  if (legacyWindows != null && await legacyWindows.exists()) {
    return legacyWindows;
  }
  return current;
}
