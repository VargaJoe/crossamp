// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:io';

import 'package:path/path.dart' as p;

/// Keep one XDG profile whether or not the system has the unversioned
/// libgio development symlink used by path_provider_linux to read the app ID.
Directory linuxPlayerDirectory(Map<String, String> environment) {
  final data = environment['XDG_DATA_HOME'] ?? '';
  final home = environment['HOME'] ?? '';
  if (p.posix.isAbsolute(data)) {
    return Directory(p.posix.join(data, 'app.crossamp.player'));
  }
  if (!p.posix.isAbsolute(home)) {
    throw const FileSystemException('No absolute XDG data or home directory');
  }
  return Directory(
      p.posix.join(home, '.local', 'share', 'app.crossamp.player'));
}

/// An explicit Windows profile keeps portable trials separate from user state.
/// Invalid explicit input fails startup instead of falling back to user data.
Directory? explicitPlayerDirectory(List<String> arguments,
    {required bool windows}) {
  final options = arguments
      .where(
          (value) => value == '--data-dir' || value.startsWith('--data-dir='))
      .toList();
  if (options.isEmpty) return null;
  if (!windows || options.length != 1 || options.single == '--data-dir') {
    throw const FormatException('Use one --data-dir=<absolute Windows folder>');
  }
  final value = options.single.substring('--data-dir='.length);
  final windowsPath = p.Context(style: p.Style.windows);
  if (value.trim().isEmpty ||
      !windowsPath.isAbsolute(value) ||
      windowsPath.isRootRelative(value)) {
    throw const FormatException('The data directory must be an absolute path');
  }
  return Directory(windowsPath.normalize(value));
}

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
