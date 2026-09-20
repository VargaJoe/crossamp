import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../src/rust/api/player.dart' as native;

enum TransitionMode {
  original('original', 'Original',
      'Preserves the original audio, including silence between tracks.'),
  crossfade('crossfade', 'Crossfade',
      'Skips edge silence and overlaps consecutive tracks.'),
  beatSync('beatSync', 'Beat-synced crossfade',
      'Aligns the overlap to detected beats when reliable; otherwise uses crossfade.');

  const TransitionMode(this.wire, this.label, this.description);
  final String wire, label, description;

  static TransitionMode parse(Object? value) =>
      values.firstWhere((mode) => mode.wire == value, orElse: () => crossfade);
}

// Zero selects native automatic timing; fixed durations and the default stay stable.
const transitionDurationsMs = [0, 1000, 2000, 3000, 5000, 8000, 10000];
const autoTransitionDescription =
    'Auto responds to a sustained quiet ending; quiet passages within a track are preserved.';

int restoreTransitionDuration(Object? value) =>
    value is num && transitionDurationsMs.contains(value)
        ? value.toInt()
        : 5000;

class Playback {
  const Playback(
      {this.path = '',
      this.title = '',
      this.status = 'stopped',
      this.positionMs = 0,
      this.durationMs = 0,
      this.volume = 0.7,
      this.transitionMode = 'original',
      this.transitionPhase = 'idle',
      this.transitionProgress = 0,
      this.transitionOutgoingPath = '',
      this.transitionIncomingPath = '',
      this.transitionNotice,
      this.error});
  final String path, title, status;
  final String? error;
  final int positionMs, durationMs;
  final double volume;
  final String transitionMode, transitionPhase;
  final double transitionProgress;
  final String transitionOutgoingPath, transitionIncomingPath;
  final String? transitionNotice;
  Map<String, dynamic> toJson() => {
        'path': path,
        'title': title,
        'status': status,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'volume': volume,
        'error': error,
        'transitionMode': transitionMode,
        'transitionPhase': transitionPhase,
        'transitionProgress': transitionProgress,
        'transitionOutgoingPath': transitionOutgoingPath,
        'transitionIncomingPath': transitionIncomingPath,
        'transitionNotice': transitionNotice,
      };
  factory Playback.fromJson(Map<String, dynamic> data) => Playback(
      path: data['path'] as String? ?? '',
      title: data['title'] as String? ?? '',
      status: data['status'] as String? ?? 'stopped',
      positionMs: (data['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (data['durationMs'] as num?)?.toInt() ?? 0,
      volume: (data['volume'] as num?)?.toDouble() ?? 0.7,
      error: data['error'] as String?,
      transitionMode: data['transitionMode'] as String? ?? 'original',
      transitionPhase: data['transitionPhase'] as String? ?? 'idle',
      transitionProgress: (data['transitionProgress'] as num?)?.toDouble() ?? 0,
      transitionOutgoingPath: data['transitionOutgoingPath'] as String? ?? '',
      transitionIncomingPath: data['transitionIncomingPath'] as String? ?? '',
      transitionNotice: data['transitionNotice'] as String?);
}

abstract class AudioBackend {
  Future<Playback> load(String path);
  Future<Playback> play();
  Future<Playback> pause();
  Future<Playback> stop();
  Future<Playback> seek(int ms);
  Future<Playback> volume(double value);
  Future<Playback> snapshot();
  Future<Playback> queue(List<String> paths, bool shuffle, bool repeat);
  Future<Playback> next();
  Future<Playback> previous();
  Future<Playback> equalizer(bool enabled, double preamp, List<double> bands);
  Future<Playback> transition(TransitionMode mode, int durationMs);
}

class NativeAudioBackend implements AudioBackend {
  Playback _convert(native.PlayerSnapshot s) {
    return Playback(
        path: s.path,
        title: s.title,
        status: s.status,
        positionMs: s.positionMs.toInt(),
        durationMs: s.durationMs.toInt(),
        volume: s.volume,
        error: s.error,
        transitionMode: s.transitionMode,
        transitionPhase: s.transitionPhase,
        transitionProgress: s.transitionProgress,
        transitionOutgoingPath: s.transitionOutgoingPath,
        transitionIncomingPath: s.transitionIncomingPath,
        transitionNotice: s.transitionNotice);
  }

  @override
  Future<Playback> load(String path) async =>
      _convert(await native.playerLoad(path: path));
  @override
  Future<Playback> play() async => _convert(await native.playerPlay());
  @override
  Future<Playback> pause() async => _convert(await native.playerPause());
  @override
  Future<Playback> stop() async => _convert(await native.playerStop());
  @override
  Future<Playback> seek(int ms) async =>
      _convert(await native.playerSeek(positionMs: BigInt.from(ms)));
  @override
  Future<Playback> volume(double value) async =>
      _convert(await native.playerSetVolume(volume: value));
  @override
  Future<Playback> snapshot() async => _convert(await native.playerSnapshot());
  @override
  Future<Playback> queue(List<String> paths, bool shuffle, bool repeat) async =>
      _convert(await native.playerSetQueue(
          paths: paths, shuffle: shuffle, repeat: repeat));
  @override
  Future<Playback> next() async => _convert(await native.playerNext());
  @override
  Future<Playback> previous() async => _convert(await native.playerPrevious());
  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) async =>
      _convert(await native.playerSetTransition(
          mode: mode.wire, durationMs: durationMs));
  @override
  Future<Playback> equalizer(
          bool enabled, double preamp, List<double> bands) async =>
      _convert(await native.playerSetEqualizer(
          enabled: enabled, preampDb: preamp, bandsDb: bands));
}

class TrackItem {
  const TrackItem(this.path, this.title, [this.durationMs = 0]);
  final String path, title;
  final int durationMs;
  Map<String, dynamic> toJson() =>
      {'path': path, 'title': title, 'durationMs': durationMs};
  factory TrackItem.fromJson(Map<String, dynamic> data) => TrackItem(
      data['path'] as String,
      data['title'] as String,
      (data['durationMs'] as num?)?.toInt() ?? 0);
}

/// Owns editable playlist metadata and UI commands. Rust owns playback order
/// and automatic advancement; auxiliary windows only send commands here.
class PlayerController extends ChangeNotifier {
  PlayerController(
      {required this.backend, required this.storage, this.poll = true});
  final AudioBackend backend;
  final File storage;
  final bool poll;
  static const extensions = {'.mp3', '.flac', '.wav', '.ogg'};
  List<TrackItem> tracks = [];
  Playback playback = const Playback();
  int currentIndex = -1;
  String? skinPath, error;
  bool eqVisible = false,
      playlistVisible = true,
      shuffle = false,
      repeat = false,
      eqEnabled = false;
  double scale = 1, preamp = 0;
  TransitionMode transitionMode = TransitionMode.original;
  int transitionDurationMs = 5000;
  List<double> bands = List.filled(10, 0);
  Timer? _timer, _saveTimer;
  Future<void> _commands = Future.value(), _writes = Future.value();
  int _pending = 0;
  int _commandRevision = 0;
  int _stateRevision = 0;
  bool _polling = false, _disposed = false;

  Future<void> initialize() {
    // Startup participates in the same command order as user actions. No source
    // may load before restored queue, transition, volume and EQ are applied.
    _pending++;
    _commandRevision++;
    return _commands = _commands.then((_) async {
      try {
        await _initialize();
      } catch (e) {
        // Keep the command chain usable even if startup fails outside its
        // storage/backend recovery blocks.
        error = 'Could not initialize player: $e';
        _notify();
      } finally {
        _pending--;
      }
    });
  }

  Future<void> _initialize() async {
    var restoredMode = TransitionMode.crossfade;
    var restoredDuration = 5000;
    try {
      if (await storage.exists()) {
        final data =
            jsonDecode(await storage.readAsString()) as Map<String, dynamic>;
        restoredMode = TransitionMode.parse(data['transitionMode']);
        restoredDuration =
            restoreTransitionDuration(data['transitionDurationMs']);
        tracks = (data['tracks'] as List? ?? [])
            .map((e) => TrackItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        currentIndex = (data['currentIndex'] as num?)?.toInt() ?? -1;
        if (currentIndex >= tracks.length || currentIndex < -1) {
          currentIndex = -1;
        }
        skinPath = data['skinPath'] as String?;
        eqVisible = data['eqVisible'] == true;
        playlistVisible = data['playlistVisible'] != false;
        shuffle = data['shuffle'] == true;
        repeat = data['repeat'] == true;
        scale = data['scale'] == 2 ? 2 : 1;
        playback = Playback(
            volume:
                ((data['volume'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 1.0));
        eqEnabled = data['eqEnabled'] == true;
        preamp = ((data['preamp'] as num?)?.toDouble() ?? 0).clamp(-12.0, 12.0);
        final saved = data['bands'];
        if (saved is List && saved.length == 10) {
          bands = saved
              .map((e) => (e as num).toDouble().clamp(-12.0, 12.0))
              .toList();
        }
      }
    } catch (e) {
      error = 'Could not restore player: $e';
    }
    try {
      // Restore before publishing any sources; startup must remain idle.
      final restoredVolume = playback.volume;
      _adopt(await backend.transition(restoredMode, restoredDuration));
      transitionMode = restoredMode;
      transitionDurationMs = restoredDuration;
      playback = await backend.volume(restoredVolume);
      playback = await backend.equalizer(eqEnabled, preamp, bands);
      await _publishQueue(tracks);
    } catch (e) {
      error = 'Could not restore player: $e';
    }
    if (poll) {
      _timer =
          Timer.periodic(const Duration(milliseconds: 250), (_) => pollNow());
    }
    _notify();
  }

  void _notify() {
    _stateRevision++;
    if (!_disposed) notifyListeners();
  }

  Future<void> _run(Future<void> Function() operation) {
    _pending++;
    _commandRevision++;
    return _commands = _commands.then((_) async {
      try {
        error = null;
        await operation();
      } catch (e) {
        error = e.toString();
      } finally {
        _pending--;
        _notify();
        scheduleSave();
      }
    });
  }

  Future<void> pollNow() async {
    if (_pending > 0 || _polling || _disposed) return;
    _polling = true;
    final revision = _commandRevision;
    try {
      final snapshot = await backend.snapshot();
      if (_pending > 0 || _disposed || revision != _commandRevision) return;
      final changedTrack = snapshot.path != playback.path ||
          snapshot.title != playback.title ||
          snapshot.durationMs != playback.durationMs;
      _adopt(snapshot);
      _notify();
      if (changedTrack) scheduleSave();
    } catch (e) {
      if (_disposed || revision != _commandRevision) return;
      error = e.toString();
      _notify();
    } finally {
      _polling = false;
    }
  }

  void _adopt(Playback snapshot) {
    playback = snapshot;
    if (snapshot.error != null) error = snapshot.error;
    if (snapshot.path.isEmpty) return; // Retain the restored, idle selection.
    currentIndex = tracks.indexWhere((track) => track.path == snapshot.path);
    if (currentIndex >= 0) {
      final old = tracks[currentIndex];
      tracks[currentIndex] = TrackItem(
          old.path,
          snapshot.title.isEmpty ? old.title : snapshot.title,
          snapshot.durationMs);
    }
  }

  Future<void> _publishQueue(List<TrackItem> updated,
      {bool? shuffled, bool? repeated}) async {
    final selectedPath = currentIndex >= 0 && currentIndex < tracks.length
        ? tracks[currentIndex].path
        : null;
    final nextShuffle = shuffled ?? shuffle;
    final nextRepeat = repeated ?? repeat;
    final snapshot = await backend.queue(
        updated.map((track) => track.path).toList(), nextShuffle, nextRepeat);
    tracks = updated;
    shuffle = nextShuffle;
    repeat = nextRepeat;
    if (snapshot.path.isEmpty) {
      currentIndex = tracks.indexWhere((track) => track.path == selectedPath);
    }
    _adopt(snapshot);
  }

  Future<void> _loadIndex(int index) async {
    if (index < 0 || index >= tracks.length) return;
    final loaded = await backend.load(tracks[index].path);
    _adopt(loaded);
    _adopt(await backend.play());
  }

  Future<void> playIndex(int index) => _run(() => _loadIndex(index));
  Future<void> play() => _run(() async {
        if (tracks.isEmpty) return;
        _adopt(await backend.snapshot());
        if (playback.path.isEmpty || currentIndex < 0) {
          await _loadIndex(currentIndex < 0 ? 0 : currentIndex);
        } else {
          _adopt(await backend.play());
        }
      });
  Future<void> pause() => _run(() async {
        _adopt(await backend.pause());
      });
  Future<void> stop() => _run(() async {
        _adopt(await backend.stop());
      });
  Future<void> seek(Duration value) => _run(() async {
        _adopt(await backend
            .seek(value.inMilliseconds < 0 ? 0 : value.inMilliseconds));
      });
  Future<void> setVolume(double value) => _run(() async {
        _adopt(await backend.volume(value.clamp(0.0, 1.0)));
      });
  Future<void> next() => _run(() async {
        if (tracks.isNotEmpty) _adopt(await backend.next());
      });
  Future<void> previous() => _run(() async {
        if (tracks.isNotEmpty) _adopt(await backend.previous());
      });

  Future<void> addFiles(List<String> paths, {bool autoplay = true}) =>
      _run(() async {
        final start = tracks.length;
        final updated = List<TrackItem>.of(tracks);
        final existing = tracks.map((t) => t.path).toSet();
        for (final path in paths) {
          final absolute = p.normalize(p.absolute(path));
          if (!extensions.contains(p.extension(absolute).toLowerCase()) ||
              !existing.add(absolute)) {
            continue;
          }
          if (await File(absolute).exists()) {
            updated.add(TrackItem(absolute, p.basename(absolute)));
          }
        }
        if (updated.length == start) {
          error = 'No new supported audio files were found.';
          return;
        }
        await _publishQueue(updated);
        if (autoplay) await _loadIndex(start);
      });
  Future<void> addFolder(String path) async {
    try {
      final files = <String>[];
      await for (final entity
          in Directory(path).list(recursive: true, followLinks: false)) {
        if (entity is File &&
            extensions.contains(p.extension(entity.path).toLowerCase())) {
          files.add(entity.path);
        }
      }
      files.sort();
      await addFiles(files, autoplay: tracks.isEmpty);
    } catch (e) {
      error = 'Could not scan folder: $e';
      _notify();
    }
  }

  Future<void> remove(int index) => _run(() async {
        if (index < 0 || index >= tracks.length) return;
        final updated = List<TrackItem>.of(tracks)..removeAt(index);
        await _publishQueue(updated);
      });
  Future<void> clear() => _run(() async {
        await _publishQueue([]);
        currentIndex = -1;
      });
  Future<void> reorder(int oldIndex, int newIndex) => _run(() async {
        if (oldIndex < 0 ||
            oldIndex >= tracks.length ||
            newIndex < 0 ||
            newIndex > tracks.length) {
          return;
        }
        final updated = List<TrackItem>.of(tracks);
        if (newIndex > oldIndex) newIndex--;
        updated.insert(newIndex, updated.removeAt(oldIndex));
        await _publishQueue(updated);
      });
  void setSkin(String? path) {
    skinPath = path;
    _notify();
    scheduleSave();
  }

  void setPanel(String panel, bool visible) {
    if (panel == 'equalizer') eqVisible = visible;
    if (panel == 'playlist') playlistVisible = visible;
    _notify();
    scheduleSave();
  }

  void setScale(double value) {
    scale = value == 2 ? 2 : 1;
    _notify();
    scheduleSave();
  }

  Future<void> toggleShuffle() =>
      _run(() => _publishQueue(List<TrackItem>.of(tracks), shuffled: !shuffle));

  Future<void> toggleRepeat() =>
      _run(() => _publishQueue(List<TrackItem>.of(tracks), repeated: !repeat));

  Future<void> setTransition({TransitionMode? mode, int? durationMs}) =>
      _run(() async {
        final nextMode = mode ?? transitionMode;
        final nextDuration = durationMs ?? transitionDurationMs;
        if (!transitionDurationsMs.contains(nextDuration)) {
          throw ArgumentError(
              'Choose Auto or a transition length of 1, 2, 3, 5, 8 or 10 seconds.');
        }
        final snapshot = await backend.transition(nextMode, nextDuration);
        // Native errors must not commit a preference that was never applied.
        _adopt(snapshot);
        transitionMode = nextMode;
        transitionDurationMs = nextDuration;
      });

  void dismissError() {
    error = null;
    _notify();
  }

  void reportError(Object e) {
    error = e.toString();
    _notify();
  }

  Future<void> setEqualizer(
          {bool? enabled,
          double? gain,
          int? band,
          double? preampDb,
          bool reset = false}) =>
      _run(() async {
        final nextBands =
            reset ? List<double>.filled(10, 0) : List<double>.from(bands);
        if (band != null && band >= 0 && band < 10 && gain != null) {
          nextBands[band] = gain.clamp(-12.0, 12.0);
        }
        final nextPreamp =
            reset ? 0.0 : (preampDb ?? preamp).clamp(-12.0, 12.0);
        final nextEnabled = enabled ?? eqEnabled;
        _adopt(await backend.equalizer(nextEnabled, nextPreamp, nextBands));
        bands = nextBands;
        preamp = nextPreamp;
        eqEnabled = nextEnabled;
      });
  Map<String, dynamic> toJson() => {
        'stateRevision': _stateRevision,
        'tracks': tracks.map((t) => t.toJson()).toList(),
        'currentIndex': currentIndex,
        'playback': playback.toJson(),
        'skinPath': skinPath,
        'error': error,
        'eqVisible': eqVisible,
        'playlistVisible': playlistVisible,
        'shuffle': shuffle,
        'repeat': repeat,
        'transitionMode': transitionMode.wire,
        'transitionDurationMs': transitionDurationMs,
        'scale': scale,
        'eqEnabled': eqEnabled,
        'preamp': preamp,
        'bands': bands,
        'volume': playback.volume,
      };
  void scheduleSave() {
    if (_disposed) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 300), () => save());
  }

  Future<void> save() {
    _saveTimer?.cancel();
    final contents = jsonEncode(toJson()
      ..remove('playback')
      ..remove('stateRevision')
      ..remove('error'));
    return _writes = _writes.then((_) async {
      try {
        await storage.parent.create(recursive: true);
        final temporary = File('${storage.path}.tmp');
        await temporary.writeAsString(contents, flush: true);
        await temporary.rename(storage.path);
      } catch (e) {
        error = 'Could not save playlist: $e';
        _notify();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _saveTimer?.cancel();
    super.dispose();
  }
}
