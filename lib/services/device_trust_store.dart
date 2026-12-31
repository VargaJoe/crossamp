// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// The native hosts protect data for the current OS user. Never fall back to
/// storing pairing material in preferences or the library database.
abstract interface class DeviceTrustStore {
  Future<String?> read();
  Future<void> write(String? value);
}

class PlatformDeviceTrustStore implements DeviceTrustStore {
  const PlatformDeviceTrustStore(this.folder);
  final Directory folder;

  static DeviceTrustStore? forProfile(Directory folder) =>
      Platform.isWindows || Platform.isAndroid
          ? PlatformDeviceTrustStore(folder)
          : null;

  static const _windows = MethodChannel('crossamp/system');
  static const _android = MethodChannel('crossamp/android');

  File get _file => File('${folder.path}/paired-devices.bin');

  @override
  Future<String?> read() async {
    if (Platform.isAndroid) return _android.invokeMethod<String>('readTrust');
    final file = _file;
    if (!await file.exists()) return null;
    if (await file.length() > 65536) throw const FormatException();
    final bytes = await _windows.invokeMethod<Uint8List>(
        'unsealTrust', await file.readAsBytes());
    return utf8.decode(bytes!);
  }

  @override
  Future<void> write(String? value) async {
    if (Platform.isAndroid) {
      await _android.invokeMethod<void>('writeTrust', value);
      return;
    }
    final file = _file;
    if (value == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    final ciphertext =
        await _windows.invokeMethod<Uint8List>('sealTrust', utf8.encode(value));
    await folder.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(ciphertext!, flush: true);
    await tmp.rename(file.path);
  }
}
