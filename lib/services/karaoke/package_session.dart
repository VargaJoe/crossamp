// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import '../../src/rust/api/player.dart' as engine;
import '../android_runtime.dart';
import 'karaoke_repository.dart';
import 'lyrics.dart';
import 'portable_package.dart';
import 'stem_worker.dart';
import 'whisper_draft.dart';

typedef _Map = Map<String, dynamic>;
typedef PackageSelection = ({
  String id,
  String path,
  String title,
  int durationMs,
  String? lyrics
});
typedef _Transfer = ({
  SendPort reply,
  String archive,
  String? destination,
  PortableSong? song
});

Future<void> _transfer(_Transfer request) async {
  final stop = ReceivePort();
  bool cancelled = false;
  stop.listen((_) {
    cancelled = true;
  });
  request.reply.send(stop.sendPort);
  int last = -1;
  void progress(double value) {
    final percent = (value * 100).floor();
    if (percent != last) {
      last = percent;
      request.reply.send(value);
    }
  }

  try {
    final song = request.song;
    final file = File(request.archive);
    if (song != null) {
      await PortablePackage.write(
          output: file,
          backing: song.backing,
          guide: song.guide,
          lyrics: song.lyrics,
          title: song.title,
          provenance: song.provenance,
          progress: progress,
          cancelled: () => cancelled);
      request.reply.send(true);
    } else {
      final result = await PortablePackage.read(
          archive: file,
          packages: Directory(request.destination!),
          progress: progress,
          cancelled: () => cancelled);
      request.reply.send(result);
    }
  } catch (e) {
    request.reply.send(e.toString());
  } finally {
    stop.close();
  }
}

/// All paths come from the local queue, an explicit picker or an app-owned job.
/// Neither another window nor a peer can submit an executable or output path.
class PackageSession {
  PackageSession(
      {required this.root,
      required this.changed,
      required this.activate,
      required this.allowed,
      this.ffmpeg,
      this.chooseFile,
      this.chooseOutput,
      this.setGuide});
  final Directory root;
  final void Function() changed;
  final bool Function() allowed;
  final Future<void> Function(PortableSong) activate;
  final String? ffmpeg;
  final Future<File?> Function(bool guide)? chooseFile;
  final Future<String?> Function(String name)? chooseOutput;
  final Future<void> Function(String path, double gain)? setGuide;
  Directory get _packages => Directory(p.join(root.path, 'packages'));
  Directory get _tools => Directory(p.join(root.path, 'tools'));
  final _catalog = <String, PortableSong>{};
  final _gains = <String, double>{};
  Directory? _job;
  PortableSong? _draft;
  String? _sourceId, _notice, _error, _phase;
  double _progress = 0;
  bool _installed = false,
      _closed = false,
      _cancelled = false,
      _committing = false;
  StemWorker? _stems;
  WhisperDraft? _whisper;
  SendPort? _stop;
  Future<void>? _pending;
  bool get _windows => Platform.isWindows || ffmpeg != null;

  Map<String, dynamic> snapshot(PackageSelection? selected) {
    final song = _catalog[selected?.path];
    final draft = _draft;
    return {
      'windows': _windows,
      'phase': _phase,
      'progress': _progress,
      'installed': _installed,
      'notice': _notice,
      'error': _error,
      'canCancel': _phase != null && !_committing,
      'canCreate': selected != null && selected.durationMs <= 1800000,
      if (song?.guide != null) 'guide': _gains[selected!.path] ?? 0.0,
      'songs': [
        for (final s in _catalog.values)
          {
            'title': s.title,
            'id': p.basename(s.backing.parent.path),
            'guide': s.guide != null
          }
      ],
      if (draft != null)
        'review': {
          'id': p.basename(_job!.path),
          'title': draft.title,
          'lyrics': draft.lyrics ?? '',
          'durationMs': draft.frames ~/ 48,
          'guide': draft.guide != null,
          'provenance': draft.provenance,
          'selected': _sourceId == selected?.id,
          'bytes': (draft.frames * 4 + 44) * (draft.guide == null ? 1 : 2)
        }
    };
  }

  Future<void> open() async {
    if (_pending != null) return;
    _closed = false;
    await _perform('Reading saved packages', () async {
      _installed = await WhisperDraft(_tools).home.exists();
      if (!await _packages.exists()) return;
      final found = <String, PortableSong>{};
      await for (final d in _packages.list(followLinks: false)) {
        _check();
        if (d is! Directory ||
            !RegExp(r'^[0-9a-f]{32}$').hasMatch(p.basename(d.path))) {
          continue;
        }
        try {
          File file(String name) => File(p.join(d.path, name));
          final manifest = file('manifest.json');
          if (await manifest.length() > 16384) continue;
          final m = jsonDecode(await manifest.readAsString()) as Map;
          final b = file('backing.wav');
          final g = m['sha256']['guide.wav'] == null ? null : file('guide.wav');
          final frames = m['frames'] as int;
          if (m['version'] != 1 ||
              m['sampleRate'] != 48000 ||
              frames < 1 ||
              frames > 86400000 ||
              await b.length() != frames * 4 + 44 ||
              (g != null && await g.length() != frames * 4 + 44)) {
            continue;
          }
          found[b.path] = PortableSong(
              title: m['title'] as String,
              backing: b,
              guide: g,
              lyrics: null,
              frames: frames,
              provenance: m['provenance'] as String);
        } on Object {
          continue;
        }
      }
      _catalog
        ..clear()
        ..addAll(found);
    });
  }

  void _check() {
    if (_closed || _cancelled || !allowed()) {
      throw const KaraokeCancelledException();
    }
  }

  void _report(double value) {
    if (_closed || _cancelled) return;
    if ((value * 100).floor() == (_progress * 100).floor()) return;
    _progress = value;
    changed();
  }

  Future<void> _perform(String phase, Future<void> Function() body) {
    if (_pending != null || _closed || !allowed()) return Future.value();
    final done = Completer<void>();
    _pending = done.future;
    _phase = phase;
    _progress = 0;
    _error = null;
    _notice = null;
    _cancelled = false;
    changed();
    unawaited(() async {
      try {
        await body();
      } catch (e) {
        if (_cancelled || e is KaraokeCancelledException) {
          _notice = 'Cancelled.';
        } else if (e is FileSystemException) {
          _error =
              'File operation failed. Check free space, access and the destination name. ${e.message}';
        } else {
          _error = e is StateError ? e.message : e.toString();
        }
      } finally {
        _phase = null;
        _stems = null;
        _whisper = null;
        _stop = null;
        _committing = false;
        _pending = null;
        done.complete();
        if (!_closed) changed();
      }
    }());
    return done.future;
  }

  void cancel() {
    if (_committing) return;
    _cancelled = true;
    _stop?.send(true);
    _stems?.cancel();
    _whisper?.cancel();
  }

  Future<void> close() async {
    _closed = true;
    cancel();
    await _pending;
    await _discard();
  }

  Future<void> _discard() async {
    final job = _job;
    _draft = null;
    _sourceId = null;
    if (job != null && await job.exists()) await job.delete(recursive: true);
    _job = null;
  }

  Future<PortableSong?> _io(File file, {PortableSong? song}) async {
    _check();
    final events = ReceivePort();
    try {
      await Isolate.spawn<_Transfer>(
          _transfer,
          (
            reply: events.sendPort,
            archive: file.path,
            destination: song == null ? _packages.path : null,
            song: song
          ),
          onError: events.sendPort,
          onExit: events.sendPort);
      await for (final message in events) {
        if (message is SendPort) {
          _stop = message;
          if (_cancelled) message.send(true);
        } else if (message is double) {
          _report(message);
        } else if (message is PortableSong) {
          return message;
        } else if (message == true) {
          return null;
        } else {
          throw StateError(message is String
              ? message
              : 'Could not process this karaoke package.');
        }
      }
      throw StateError('Package worker stopped.');
    } finally {
      events.close();
      _stop = null;
    }
  }

  Future<File?> _pick(bool guide) async {
    if (chooseFile != null) return chooseFile!(guide);
    final pick = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        dialogTitle: guide
            ? 'Choose the matching vocal stem'
            : 'Open a CrossAmp karaoke package',
        allowedExtensions: guide ? ['wav', 'ogg', 'mp3', 'flac'] : ['zip']);
    final path = pick?.files.firstOrNull?.path;
    return path == null ? null : File(path);
  }

  Future<void> _import() async {
    Directory? managed;
    try {
      File? file;
      if (Platform.isAndroid) {
        final choice = await AndroidRuntime.pick('karaokePackage');
        final name = AndroidRuntime.paths(choice).singleOrNull;
        if (name == null) return;
        if (p.dirname(name) != choice?['root']) {
          throw const FormatException('Invalid package selection.');
        }
        file = File(name);
        managed = file.parent;
      } else {
        file = await _pick(false);
      }
      if (file == null) return;
      final result = (await _io(file))!;
      _committing = true;
      _catalog[result.backing.path] = result;
      await activate(result);
      _notice = 'Added ${result.title}. Use Play selected to start.';
    } finally {
      if (managed != null) await managed.delete(recursive: true);
    }
  }

  Future<void> _prepare(PackageSelection selection, String mode) async {
    if (!const {'manual', 'pair', 'center'}.contains(mode)) {
      throw ArgumentError('Unknown mode.');
    }
    if (selection.durationMs > 1800000) {
      throw StateError('Choose a song up to 30 minutes.');
    }
    final guide = mode == 'pair' ? await _pick(true) : null;
    if (mode == 'pair' && guide == null) return;
    _check();
    await root.create(recursive: true);
    final job = await root.createTemp('prepare-');
    _job = job;
    try {
      _check();
      _stems = StemWorker(
          ffmpeg: ffmpeg ??
              p.join(p.dirname(Platform.resolvedExecutable), 'ffmpeg.exe'));
      await _stems!.prepare(
          source: File(selection.path),
          guide: guide,
          separate: mode == 'center',
          directory: job,
          progress: _report);
      _check();
      final backing = File(p.join(job.path, 'backing.wav'));
      final vocal = File(p.join(job.path, 'guide.wav'));
      _sourceId = selection.id;
      _draft = PortableSong(
          title: selection.title,
          backing: backing,
          guide: await vocal.exists() ? vocal : null,
          lyrics: selection.lyrics,
          frames: ((await backing.length()) - 44) ~/ 4,
          provenance: mode == 'center' ? 'center' : 'manual');
      _notice = 'Check the title, lyrics and timing before saving.';
    } catch (_) {
      await _discard();
      rethrow;
    }
  }

  Future<void> _transcribe(PortableSong song) async {
    if ((song.lyrics ?? '').trim().isNotEmpty) {
      throw StateError('Existing lyrics take priority.');
    }
    if (song.guide == null) throw StateError('Prepare a vocal stem first.');
    final worker = _whisper = WhisperDraft(_tools);
    final result =
        await worker.transcribe(song.guide!, _job!, song.frames ~/ 48);
    _check();
    _draft = PortableSong(
        title: song.title,
        backing: song.backing,
        guide: song.guide,
        lyrics: result.text,
        frames: song.frames,
        provenance: song.provenance);
    _notice = result.text.isEmpty
        ? 'No reliable lines found. Enter lyrics manually.'
        : 'Automatic draft. Check every line and timestamp. Uncertain or omitted segments: ${result.uncertain}.';
  }

  Future<void> _save(PortableSong song, _Map args) async {
    final title = (args['title'] as String).trim();
    final text = (args['lyrics'] as String).trim();
    if (title.isEmpty || title.length > 512) {
      throw StateError('Enter a title of 1–512 characters.');
    }
    if (text.isNotEmpty) {
      final sheet = LyricSheet.parse(utf8.encode(text));
      if (sheet.warnings.isNotEmpty ||
          sheet.cues.any((c) => c.timeMs < 0 || c.timeMs * 48 >= song.frames)) {
        throw StateError('Correct the lyric timing before saving.');
      }
    }
    final name =
        '${title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')}.crossamp-karaoke.zip';
    final chosen = chooseOutput != null
        ? await chooseOutput!(name)
        : await FilePicker.platform.saveFile(
            dialogTitle: 'Save a new karaoke package',
            fileName: name,
            type: FileType.custom,
            allowedExtensions: ['zip']);
    if (chosen == null) return;
    final out = File(chosen.toLowerCase().endsWith('.zip')
        ? chosen
        : '$chosen.crossamp-karaoke.zip');
    if (p.isWithin(_job!.path, out.absolute.path) || await out.exists()) {
      throw StateError('Choose a new file outside the preparation folder.');
    }
    await _io(out,
        song: PortableSong(
            title: title,
            backing: song.backing,
            guide: args['includeGuide'] == true ? song.guide : null,
            lyrics: text.isEmpty ? null : text,
            frames: song.frames,
            provenance: song.provenance));
    _committing = true;
    _notice = 'Saved ${out.path}. Open the package here or on another device.';
    await _discard();
  }

  Future<void> run(
      String op, Map<String, dynamic> args, PackageSelection? selected) async {
    if (op == 'cancel') {
      cancel();
      return;
    }
    if (_pending != null || _closed || !allowed()) return;
    final draft = _draft;
    if (op == 'guide' &&
        selected != null &&
        args['id'] == selected.id &&
        _catalog[selected.path]?.guide != null) {
      final gain = (args['gain'] as num).toDouble();
      if (!(gain >= 0 && gain <= 1)) return;
      try {
        await (setGuide?.call(selected.path, gain) ??
            engine.karaokeGuide(path: selected.path, gain: gain));
        _gains[selected.path] = gain;
      } catch (e) {
        _error = e.toString();
      }
      changed();
    } else if (op == 'open' && draft == null) {
      await _perform('Checking package', _import);
    } else if (op == 'select' && draft == null) {
      final s = _catalog.values
          .where((s) => p.basename(s.backing.parent.path) == args['id'])
          .firstOrNull;
      if (s != null) {
        await _perform('Adding to queue', () async {
          _committing = true;
          await activate(s);
        });
      }
    } else if (_windows) {
      if (op == 'install') {
        await _perform('Installing local transcription', () async {
          _whisper = WhisperDraft(_tools);
          await _whisper!.install(_report);
          _installed = true;
          _notice = 'Offline transcription is ready.';
        });
      } else if (op == 'prepare' &&
          draft == null &&
          selected != null &&
          selected.id == args['id']) {
        await _perform('Preparing stems',
            () => _prepare(selected, args['mode'] as String));
      } else if (draft != null && args['job'] == p.basename(_job!.path)) {
        if (op == 'transcribe') {
          await _perform('Transcribing locally', () => _transcribe(draft));
        }
        if (op == 'save') {
          await _perform('Writing new package', () => _save(draft, args));
        }
        if (op == 'discard') await _perform('Discarding draft', _discard);
      }
    }
  }
}
