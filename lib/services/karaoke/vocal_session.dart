// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart' as path;
import '../../src/rust/api/vocal.dart' as native;
import '../android_runtime.dart';

typedef VocalMap = Map<String, dynamic>;

String _interruption(String reason) => switch (reason) {
      'permission' =>
        'Microphone access denied. Allow microphone access in Android settings to try again.',
      'route' =>
        'The audio device changed. Refresh inputs and select a microphone.',
      'background' =>
        'Microphone stopped when CrossAmp left the foreground. Enable it again when ready.',
      'focus' =>
        'Microphone stopped after audio focus changed. Enable it again when ready.',
      'closed' => 'Microphone closed.',
      'export' =>
        'Could not save this WAV. Check free space and choose a writable destination.',
      _ => 'Microphone unavailable. Refresh inputs and try again.',
    };

String _message(Object error) {
  if (error is PlatformException) {
    if (error.code.startsWith('mic_')) {
      return _interruption(error.code.substring(4));
    }
    return error.message ?? 'Audio operation unavailable.';
  }
  if (error is StateError) return error.message;
  return error.toString();
}

class VocalPort {
  const VocalPort(this.root);
  final String root;

  Future<List<VocalMap>> devices() async {
    if (Platform.isAndroid) {
      final values =
          await AndroidRuntime.channel.invokeListMethod<Map>('micDevices');
      return values?.map(VocalMap.from).toList() ?? [];
    }
    return [
      for (final d in await native.vocalDevices()) {'id': d.id, 'name': d.name}
    ];
  }

  Future<void> startInput(String id, int token) async {
    if (Platform.isAndroid &&
        await AndroidRuntime.channel
                .invokeMethod<bool>('micStart', {'id': id, 'token': token}) !=
            true) {
      throw StateError('The selected microphone could not start.');
    }
  }

  Future<void> stopInput() async {
    if (Platform.isAndroid) {
      await AndroidRuntime.channel.invokeMethod<void>('micStop');
    }
  }

  Future<VocalMap> control(String action, String input, int token,
      VocalMap settings, VocalMap values) async {
    double value(String key) => (settings[key] as num).toDouble();
    final s = await native.vocalControl(
        action: action,
        inputId: input,
        token: token,
        root: root,
        settings: native.VocalSettings(
            music: value('music'),
            gain: value('gain'),
            monitor: settings['monitor'] == true,
            muted: settings['muted'] == true,
            echo: value('echo'),
            reverb: value('reverb')),
        dry: values['dry'] == true,
        mix: values['mix'] == true,
        compensationMs: values['compensationMs'] as int? ?? 0);
    return {
      'active': s.active,
      'recording': s.recording,
      'level': s.level,
      'frames': s.frames.toInt(),
      'dropouts': s.dropouts.toInt(),
      if (s.error != null) 'error': s.error,
      if (s.notice != null) 'notice': s.notice
    };
  }

  Future<List<VocalMap>> takes(String action, String id) async => [
        for (final t
            in await native.vocalTakes(root: root, action: action, id: id))
          {
            'id': t.id,
            'frames': t.frames.toInt(),
            'dry': t.dry,
            'mix': t.mix,
            'partial': t.partial,
            'incomplete': t.incomplete,
            'dropouts': t.dropouts.toInt(),
            'compensationMs': t.compensationMs
          }
      ];

  Future<bool> export(String id, String kind) async {
    if (!RegExp(r'^[0-9]{13}-[0-9a-f]{16}$').hasMatch(id) ||
        !const {'mix', 'dry'}.contains(kind)) {
      throw ArgumentError('Unknown take');
    }
    final source = File(path.join(root, id, '$kind.wav'));
    final name = 'CrossAmp-$id-$kind.wav';
    if (Platform.isAndroid) {
      return await AndroidRuntime.channel.invokeMethod<bool>(
              'micExport', {'path': source.path, 'name': name}) ??
          false;
    }
    final destination = await FilePicker.platform.saveFile(
        dialogTitle: 'Export recording',
        fileName: name,
        type: FileType.custom,
        allowedExtensions: ['wav']);
    if (destination == null) return false;
    final target = File(destination.toLowerCase().endsWith('.wav')
        ? destination
        : '$destination.wav');
    if (path.isWithin(root, target.absolute.path) ||
        path.basename(target.path).contains(':') ||
        !path.equals(
            await source.resolveSymbolicLinks(),
            path.join(await Directory(root).resolveSymbolicLinks(), id,
                '$kind.wav'))) {
      throw StateError('Choose a WAV file outside the recording folder.');
    }
    await target.create(exclusive: true);
    try {
      await source.openRead().pipe(target.openWrite());
    } catch (_) {
      await target.delete();
      rethrow;
    }
    return true;
  }
}

/// One local operator. Invalidate the token synchronously, including while
/// Android is waiting for permission. Never resume capture on focus recovery.
class VocalSession {
  VocalSession(this.port, this.allowed, this.changed);
  final VocalPort port;
  final bool Function() allowed;
  final void Function() changed;
  static const _defaults = {
    'music': 1.0,
    'gain': 1.0,
    'monitor': false,
    'muted': false,
    'echo': 0.0,
    'reverb': 0.0
  };
  VocalMap _settings = _defaults;
  final VocalMap _state = {'active': false, 'recording': false};
  List<VocalMap> _devices = [], _takes = [];
  Timer? _timer;
  int _epoch = 0;
  bool _requested = false, _busy = false;
  Future<VocalMap>? _opening;
  Future<void>? _poll;
  Future<void>? _closing;
  String _id = '';
  bool get active => _state['active'] == true;

  VocalMap snapshot(String status, bool local) => {
        ..._state,
        ..._settings,
        'deviceId': _id,
        'devices': _devices,
        'takes': _takes,
        'canRecord': local && status == 'playing',
        'paused': status == 'paused'
      };

  Future<void> interrupt(int token, String reason) async {
    if (!_requested || token != _epoch) return;
    await stop();
    _state['error'] = _interruption(reason);
    changed();
  }

  Future<void> stop() {
    if (_closing != null) return _closing!;
    if (!_requested) return Future.value();
    _requested = false;
    _epoch++;
    _timer?.cancel();
    return _closing = _release().whenComplete(() => _closing = null);
  }

  Future<void> _release() async {
    try {
      try {
        await port.stopInput();
      } finally {
        // Native bridge requests may execute on different workers. A close
        // must always follow an outstanding enable, even if it is still queued.
        try {
          await _opening;
        } catch (_) {
          // A failed open still releases any partial native resources.
        }
        _state.addAll(
            await port.control('disable', _id, _epoch, _settings, const {}));
      }
      _takes = await port.takes('list', '');
    } catch (e) {
      _state['error'] = _message(e);
    } finally {
      _state.addAll({'active': false, 'recording': false, 'level': 0.0});
      _settings = _defaults;
      changed();
    }
  }

  Future<void> run(String op, [VocalMap args = const {}]) async {
    if (op == 'disable') return stop();
    // A level update must never swallow a Record, Finish or Mute press.
    if (op != 'status' && _poll != null) await _poll;
    if (_busy || _closing != null || !allowed()) return;
    _busy = true;
    if (op != 'status') _state.remove('error');
    try {
      if (op == 'refresh' && !_requested) {
        _takes = await port.takes('list', '');
        _devices = await port.devices();
      } else if (op == 'enable' && !_requested) {
        final id = args['id'];
        if (!_devices.any((d) => d['id'] == id)) {
          throw StateError('Select an available microphone.');
        }
        _id = id as String;
        _requested = true;
        final token = ++_epoch;
        _state.remove('notice');
        _opening = port.control('enable', _id, token, _settings, const {});
        final result = await _opening!;
        if (token != _epoch || !allowed()) return;
        if (result['active'] != true) {
          throw StateError('Microphone unavailable.');
        }
        await port.startInput(_id, token);
        if (token != _epoch || !allowed()) return;
        _state.addAll(result);
        _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
          if (!allowed()) {
            unawaited(stop());
          } else if (_poll == null && !_busy) {
            _poll = run('status').whenComplete(() => _poll = null);
          }
        });
      } else if (active &&
          const {'status', 'settings', 'record', 'finish'}.contains(op)) {
        final token = _epoch;
        final settings = {..._settings};
        if (op == 'settings') {
          for (final key in _defaults.keys) {
            if (args.containsKey(key)) settings[key] = args[key];
          }
        }
        final wasRecording = _state['recording'] == true;
        final result = await port.control(op, _id, token, settings, args);
        if (token != _epoch) return;
        _settings = settings;
        if (op == 'record') _state.remove('notice');
        _state.addAll(result);
        if (!active) {
          await stop();
        } else if (wasRecording && result['recording'] != true) {
          _takes = await port.takes('list', '');
        }
      } else if (!_requested &&
          const {'export', 'recover', 'discard'}.contains(op)) {
        final id = args['id'] as String;
        final take = _takes.singleWhere((t) => t['id'] == id);
        if (op == 'export') {
          final kind = args['kind'] as String;
          if (take['partial'] == true ||
              !const {'dry', 'mix'}.contains(kind) ||
              take[kind] != true) {
            throw StateError('Select a finalized WAV.');
          }
          _state['notice'] =
              await port.export(id, kind) ? 'WAV exported.' : null;
        } else {
          if (take['partial'] != true) {
            throw StateError('Select an interrupted take.');
          }
          _takes = await port.takes(op, id);
          _state['notice'] = op == 'recover'
              ? 'Recovered take. Check it before exporting.'
              : 'Interrupted take discarded.';
        }
      }
    } catch (e) {
      if (op == 'enable' || op == 'status') await stop();
      _state['error'] = _message(e);
    } finally {
      _opening = null;
      if (_requested && !allowed()) await stop();
      _busy = false;
      changed();
    }
  }
}
