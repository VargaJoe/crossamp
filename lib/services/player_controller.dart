// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../src/rust/api/player.dart' as native;
import 'window_layout.dart';
import 'collection_history.dart';
import 'karaoke/source_timeline.dart';
import 'karaoke/practice.dart';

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

double restoreBalance(Object? value) =>
    value is num && value.toDouble().isFinite
        ? value.toDouble().clamp(-1.0, 1.0)
        : 0;

class Playback {
  const Playback(
      {this.path = '',
      this.title = '',
      this.streamTitle,
      this.status = 'stopped',
      this.positionMs = 0,
      this.durationMs = 0,
      this.volume = 0.7,
      this.balance = 0,
      this.sampleRate,
      this.channels,
      this.bitrateKbps,
      this.transitionMode = 'original',
      this.transitionPhase = 'idle',
      this.transitionProgress = 0,
      this.transitionOutgoingPath = '',
      this.transitionIncomingPath = '',
      this.transitionNotice,
      this.sourceGeneration = 0,
      this.practice,
      this.sourceAdvancing = false,
      this.sourceUncertaintyMs = 0,
      this.error});
  final String path, title, status;
  final String? streamTitle;
  final String? error;
  final int positionMs, durationMs;
  final double volume;
  final double balance;
  final int? sampleRate, channels, bitrateKbps;
  final String transitionMode, transitionPhase;
  final double transitionProgress;
  final String transitionOutgoingPath, transitionIncomingPath;
  final String? transitionNotice;
  final int sourceGeneration, sourceUncertaintyMs;
  final Practice? practice;
  final bool sourceAdvancing;
  Playback copyWith({String? title, int? durationMs, double? balance}) =>
      Playback(
          path: path,
          title: title ?? this.title,
          streamTitle: streamTitle,
          status: status,
          positionMs: positionMs,
          durationMs: durationMs ?? this.durationMs,
          volume: volume,
          balance: balance ?? this.balance,
          sampleRate: sampleRate,
          channels: channels,
          bitrateKbps: bitrateKbps,
          transitionMode: transitionMode,
          transitionPhase: transitionPhase,
          transitionProgress: transitionProgress,
          transitionOutgoingPath: transitionOutgoingPath,
          transitionIncomingPath: transitionIncomingPath,
          transitionNotice: transitionNotice,
          sourceGeneration: sourceGeneration,
          practice: practice,
          sourceAdvancing: sourceAdvancing,
          sourceUncertaintyMs: sourceUncertaintyMs,
          error: error);
  Map<String, dynamic> toJson() => {
        'path': path,
        'title': title,
        'streamTitle': streamTitle,
        'status': status,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'volume': volume,
        'balance': balance,
        'sampleRate': sampleRate,
        'channels': channels,
        'bitrateKbps': bitrateKbps,
        'error': error,
        'transitionMode': transitionMode,
        'transitionPhase': transitionPhase,
        'transitionProgress': transitionProgress,
        'transitionOutgoingPath': transitionOutgoingPath,
        'transitionIncomingPath': transitionIncomingPath,
        'transitionNotice': transitionNotice,
        'sourceGeneration': sourceGeneration,
        if (practice != null) 'practice': practice!.toJson(),
        'sourceAdvancing': sourceAdvancing,
        'sourceUncertaintyMs': sourceUncertaintyMs,
      };
  factory Playback.fromJson(Map<String, dynamic> data) => Playback(
      path: data['path'] as String? ?? '',
      title: data['title'] as String? ?? '',
      streamTitle: data['streamTitle'] as String?,
      status: data['status'] as String? ?? 'stopped',
      positionMs: (data['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (data['durationMs'] as num?)?.toInt() ?? 0,
      volume: (data['volume'] as num?)?.toDouble() ?? 0.7,
      balance: (data['balance'] as num?)?.toDouble() ?? 0,
      sampleRate: (data['sampleRate'] as num?)?.toInt(),
      channels: (data['channels'] as num?)?.toInt(),
      bitrateKbps: (data['bitrateKbps'] as num?)?.toInt(),
      sourceGeneration: (data['sourceGeneration'] as num?)?.toInt() ?? 0,
      practice: data['practice'] is Map
          ? Practice.fromJson(data['practice'] as Map)
          : null,
      sourceAdvancing: data['sourceAdvancing'] == true,
      sourceUncertaintyMs: (data['sourceUncertaintyMs'] as num?)?.toInt() ?? 0,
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
  Future<List<TrackMetadataProbe>> probe(List<String> paths);
}

class AudioOutput {
  const AudioOutput(this.id, this.name, {this.isDefault = false});
  final String id, name;
  final bool isDefault;
}

abstract interface class OutputAudioBackend {
  Future<List<AudioOutput>> outputDevices();
  Future<Playback> selectOutput(String? id);
}

class TrackMetadataProbe {
  const TrackMetadataProbe(
      {required this.path,
      this.title = '',
      this.artist = '',
      this.album = '',
      this.durationMs = 0,
      this.error});
  final String path, title, artist, album;
  final int durationMs;
  final String? error;
}

abstract interface class BalanceAudioBackend {
  Future<Playback> balance(double value);
}

abstract interface class KaraokeAudioBackend {
  /// Native entry pauses/reopens the visible occurrence at original source time.
  Future<Playback> karaoke(bool active);
}

abstract interface class PracticeAudioBackend {
  Future<Playback> practice(String path, Practice settings);
}

/// Platforms can retain shared playlists without offering unsupported playback.
abstract interface class RemoteSourceAudioBackend {
  bool get supportsRemoteSources;
  String? get remoteSourceUnavailableReason;
}

class NativeAudioBackend
    implements
        AudioBackend,
        BalanceAudioBackend,
        OutputAudioBackend,
        PracticeAudioBackend,
        KaraokeAudioBackend {
  @override
  Future<Playback> practice(String path, Practice settings) async =>
      _convert(await native.playerSetPractice(
          path: path,
          settings: native.PracticeSettings(
              startMs: settings.startMs,
              endMs: settings.endMs,
              tempoPercent: settings.tempoPercent,
              semitones: settings.semitones)));
  @override
  Future<Playback> karaoke(bool active) async =>
      _convert(await native.playerSetKaraoke(active: active));
  @override
  Future<List<AudioOutput>> outputDevices() async =>
      (await native.playerOutputDevices())
          .map((device) =>
              AudioOutput(device.id, device.name, isDefault: device.isDefault))
          .toList();
  @override
  Future<Playback> selectOutput(String? id) async =>
      _convert(await native.playerSetOutputDevice(id: id));
  Playback _convert(native.PlayerSnapshot s) {
    final p = s.practice;
    return Playback(
        practice: p == null
            ? null
            : Practice(
                startMs: p.startMs,
                endMs: p.endMs,
                tempoPercent: p.tempoPercent,
                semitones: p.semitones),
        path: s.path,
        title: s.title,
        streamTitle: s.streamTitle,
        status: s.status,
        positionMs: s.positionMs.toInt(),
        durationMs: s.durationMs.toInt(),
        volume: s.volume,
        balance: s.balance,
        sampleRate: s.sampleRate,
        channels: s.channels,
        bitrateKbps: s.bitrateKbps,
        sourceGeneration: s.sourceGeneration.toInt(),
        sourceAdvancing: s.sourceAdvancing,
        sourceUncertaintyMs: s.sourceUncertaintyMs,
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
  Future<Playback> balance(double value) async =>
      _convert(await native.playerSetBalance(balance: value));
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
  @override
  Future<List<TrackMetadataProbe>> probe(List<String> paths) async =>
      (await native.trackProbe(paths: paths))
          .map((item) => TrackMetadataProbe(
              path: item.path,
              title: item.title,
              artist: item.artist,
              album: item.album,
              durationMs: item.durationMs.toInt(),
              error: item.error))
          .toList(growable: false);
}

enum SourceKind { localFile, httpMedia, liveStream }

enum SourceAddMode {
  replaceAndPlay,
  appendAndPlay,
  appendKeepState,
  playNext;

  bool get replacesQueue => this == replaceAndPlay;
  bool get startsPlayback => this == replaceAndPlay || this == appendAndPlay;
  String get label => switch (this) {
        replaceAndPlay => 'Replace queue and play',
        appendAndPlay => 'Append and play',
        appendKeepState => 'Append, keep playback',
        playNext => 'Play next (Shuffle off)',
      };

  static SourceAddMode fromArguments(Map<String, dynamic> args) {
    if (args.containsKey('addMode')) {
      for (final mode in values) {
        if (mode.name == args['addMode']) return mode;
      }
      throw const FormatException('Unknown source addition mode.');
    }
    return args['autoplay'] == false ? appendKeepState : appendAndPlay;
  }
}

/// The native bridge keeps string identities; remote identities carry a type prefix.
class MediaSource {
  const MediaSource.localFile(this.locator) : kind = SourceKind.localFile;
  const MediaSource._(this.kind, this.locator);
  final SourceKind kind;
  final String locator;
  bool get isRemote => kind != SourceKind.localFile;
  bool get isLive => kind == SourceKind.liveStream;
  bool get isDeviceStream =>
      isRemote &&
      locator.startsWith('http://127.0.0.1:') &&
      Uri.tryParse(locator)?.path.startsWith('/device-stream/') == true;
  String get wire => switch (kind) {
        SourceKind.localFile => locator,
        SourceKind.httpMedia => 'crossamp-http:$locator',
        SourceKind.liveStream => 'crossamp-live:$locator',
      };

  factory MediaSource.remote(String input,
      {SourceKind kind = SourceKind.liveStream}) {
    if (kind == SourceKind.localFile) {
      throw const FormatException('Choose HTTP media or a live stream.');
    }
    if (input.length > 4096) {
      throw const FormatException('The URL must be at most 4096 characters.');
    }
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(input)) {
      throw const FormatException('The URL contains control characters.');
    }
    var value = input.trim();
    if (value.toLowerCase().startsWith('icy://')) {
      value = 'http://${value.substring(6)}';
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('@') ||
        RegExp(r'^[^:]+://[^/?#]*@').hasMatch(value) ||
        uri.hasFragment ||
        RegExp(r'\s|\\|%(?:0[0-9a-f]|1[0-9a-f]|7f)', caseSensitive: false)
            .hasMatch(value)) {
      throw const FormatException(
          'Enter an HTTP(S) URL without credentials, fragments or whitespace.');
    }
    try {
      if (uri.port < 1 || uri.port > 65535) {
        throw const FormatException('Invalid URL port.');
      }
    } on FormatException {
      throw const FormatException('Invalid URL port.');
    }
    return MediaSource._(
        kind, uri.replace(scheme: uri.scheme.toLowerCase()).toString());
  }

  factory MediaSource.fromWire(String path) {
    if (path.startsWith('crossamp-http:')) {
      return MediaSource.remote(path.substring(14), kind: SourceKind.httpMedia);
    }
    if (path.startsWith('crossamp-live:')) {
      return MediaSource.remote(path.substring(14));
    }
    return MediaSource.localFile(path);
  }

  Map<String, dynamic> toJson() => {'kind': kind.name, 'locator': locator};
  factory MediaSource.fromJson(Map<String, dynamic> data) {
    final kind = SourceKind.values.firstWhere(
        (kind) => kind.name == data['kind'],
        orElse: () =>
            throw const FormatException('Unknown media source kind.'));
    final locator = data['locator'] as String;
    return kind == SourceKind.localFile
        ? MediaSource.localFile(locator)
        : MediaSource.remote(locator, kind: kind);
  }
}

class TrackItem {
  const TrackItem(this._path, this.title,
      [this.durationMs = 0,
      this.artist = '',
      this.album = '',
      this.metadataProbed = false,
      this.libraryId])
      : _source = null,
        queueId = null;
  const TrackItem.fromSource(MediaSource source, this.title,
      [this.durationMs = 0,
      this.artist = '',
      this.album = '',
      this.metadataProbed = false,
      this.libraryId])
      : _source = source,
        _path = '',
        queueId = null;
  TrackItem.occurrence(TrackItem item, this.queueId)
      : _source = item.source,
        _path = '',
        title = item.title,
        durationMs = item.durationMs,
        artist = item.artist,
        album = item.album,
        metadataProbed = item.metadataProbed,
        libraryId = item.libraryId;
  final String? queueId;
  final String? libraryId;
  final MediaSource? _source;
  final String _path, title, artist, album;
  MediaSource get source => _source ?? MediaSource.fromWire(_path);
  String get path =>
      queueId == null ? source.wire : 'crossamp-entry:$queueId:${source.wire}';
  String get locator => source.locator;
  final int durationMs;
  final bool metadataProbed;
  String get displayTitle => artist.isEmpty ? title : '$artist – $title';
  Map<String, dynamic> toJson() => {
        'path': path,
        'queueId': queueId,
        'libraryId': libraryId,
        'source': source.toJson(),
        'title': title,
        'artist': artist,
        'album': album,
        'durationMs': durationMs,
        'metadataProbed': metadataProbed
      };
  factory TrackItem.fromJson(Map<String, dynamic> data) {
    final item = TrackItem.fromSource(
        data['source'] is Map
            ? MediaSource.fromJson(
                Map<String, dynamic>.from(data['source'] as Map))
            : MediaSource.fromWire(data['path'] as String),
        data['title'] as String,
        (data['durationMs'] as num?)?.toInt() ?? 0,
        data['artist'] as String? ?? '',
        data['album'] as String? ?? '',
        data['metadataProbed'] == true,
        data['libraryId'] as String?);
    final id = data['queueId'];
    if (id == null) return item;
    if (id is! String || !RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(id)) {
      throw const FormatException('Invalid playlist occurrence ID.');
    }
    return TrackItem.occurrence(item, id);
  }
}

class EqualizerPreset {
  const EqualizerPreset(
      {required this.name,
      required this.enabled,
      required this.preamp,
      required this.bands});

  static const flatName = 'Flat';
  static const customName = 'Custom';
  static const flat = EqualizerPreset(
      name: flatName,
      enabled: false,
      preamp: 0,
      bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);

  final String name;
  final bool enabled;
  final double preamp;
  final List<double> bands;

  static bool isValidName(String value) {
    final name = value.trim();
    if (name.isEmpty ||
        name.length > 64 ||
        name.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return false;
    }
    final lower = name.toLowerCase();
    return lower != flatName.toLowerCase() && lower != customName.toLowerCase();
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'enabled': enabled,
        'preamp': preamp,
        'bands': bands,
      };

  static EqualizerPreset? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final data = <String, dynamic>{};
    for (final entry in value.entries) {
      if (entry.key is! String) return null;
      data[entry.key as String] = entry.value;
    }
    final rawName = data['name'];
    final rawEnabled = data['enabled'];
    final rawPreamp = data['preamp'];
    final rawBands = data['bands'];
    if (rawName is! String ||
        rawEnabled is! bool ||
        rawPreamp is! num ||
        rawBands is! List ||
        rawBands.length != 10) {
      return null;
    }
    final name = rawName.trim();
    if (!isValidName(name)) return null;
    final values = <double>[];
    for (final value in rawBands) {
      if (value is! num || !value.toDouble().isFinite) return null;
      values.add(value.toDouble().clamp(-12.0, 12.0));
    }
    final preamp = rawPreamp.toDouble();
    if (!preamp.isFinite) return null;
    return EqualizerPreset(
        name: name,
        enabled: rawEnabled,
        preamp: preamp.clamp(-12.0, 12.0),
        bands: List.unmodifiable(values));
  }
}

/// Owns editable playlist metadata and UI commands. Rust owns playback order
/// and automatic advancement; auxiliary windows only send commands here.
class PlayerController extends ChangeNotifier {
  PlayerController(
      {required this.backend,
      required this.storage,
      this.poll = true,
      DateTime Function()? historyClock,
      int Function()? historyMonotonicMs,
      this.errorLifetime = const Duration(seconds: 12),
      this.noticeLifetime = const Duration(seconds: 12),
      this.radioRetryDelays = const [
        Duration(seconds: 2),
        Duration(seconds: 5),
        Duration(seconds: 10)
      ]}) {
    listeningHistory = CollectionHistoryRecorder(
        onRecord: _queueListeningRecord,
        clock: historyClock,
        monotonicMs: historyMonotonicMs);
  }
  final AudioBackend backend;
  final File storage;
  bool karaokeActive = false;
  bool _karaokeInPlace = false;
  int _karaokeStartRequests = 0;
  bool get karaokeStarting => _karaokeStartRequests > 0;
  final sourceTimeline = SourceTimeline();
  VoidCallback? onKaraokeAnchor;
  int _lastKaraokeStateMs = 0;
  Timer? _karaokeTimer;
  bool _karaokeForeground = true;
  void setKaraokeForeground(bool foreground) {
    _karaokeForeground = foreground;
    if (!karaokeActive || !poll) return;
    sourceTimeline.invalidate();
    _karaokeTimer?.cancel();
    _karaokeTimer = null;
    _timer?.cancel();
    if (foreground) {
      _karaokeTimer =
          Timer.periodic(const Duration(milliseconds: 50), (_) => pollNow());
      unawaited(pollNow());
    } else {
      _timer =
          Timer.periodic(const Duration(milliseconds: 250), (_) => pollNow());
    }
  }

  Future<void> setPractice(String occurrence, Practice settings) =>
      _run(() async {
        final engine = backend;
        if (engine is! PracticeAudioBackend ||
            playback.path != occurrence ||
            !tracks.any((track) =>
                track.path == occurrence && !track.source.isRemote) ||
            !const {'playing', 'paused'}.contains(playback.status)) {
          throw StateError('Play or pause the selected local recording first.');
        }
        settings.validate(playback.durationMs);
        listeningHistory.suspendAccounting();
        _adopt(
            await (engine as PracticeAudioBackend)
                .practice(occurrence, settings),
            historySeek: true);
      }, transportIntent: true);

  Future<void> startKaraoke(String occurrence) {
    _karaokeStartRequests++;
    return _run(() async {
      final engine = backend;
      if (engine is! KaraokeAudioBackend) {
        throw StateError('This audio backend does not support karaoke.');
      }
      // Pause first even if validation or preparation fails.
      _adopt(await backend.pause());
      if (_karaokeInPlace) {
        _adopt(await backend.transition(transitionMode, transitionDurationMs));
        _karaokeInPlace = false;
      }
      final index = tracks.indexWhere((track) => track.path == occurrence);
      if (index < 0 || tracks[index].source.isRemote) {
        throw StateError('Choose a local recording for karaoke.');
      }
      karaokeActive = true;
      _timer?.cancel();
      if (poll && _karaokeForeground) {
        _karaokeTimer ??=
            Timer.periodic(const Duration(milliseconds: 50), (_) => pollNow());
      } else if (poll) {
        _timer =
            Timer.periodic(const Duration(milliseconds: 250), (_) => pollNow());
      }
      try {
        _adopt(await (engine as KaraokeAudioBackend).karaoke(true));
        if (_activeAcceptance?.call() == false) return;
        if (playback.path != occurrence) {
          _adopt(await backend.load(occurrence));
        }
        if (_activeAcceptance?.call() == false) return;
        _adopt(await backend.play());
      } catch (_) {
        _adopt(await backend.pause());
        rethrow;
      }
    }, interruptRadio: true)
        .whenComplete(() => _karaokeStartRequests--);
  }

  /// Mobile's embedded stage follows the existing audio source. The native
  /// explicit karaoke entry deliberately reopens a paused source, so use the
  /// ordinary transition control here without touching transport or position.
  Future<void> activateKaraokeInPlace(String occurrence,
          {required int sourceGeneration,
          required int transportRevision,
          required bool Function() accepts}) =>
      _run(() async {
        bool current() =>
            accepts() &&
            this.transportRevision == transportRevision &&
            playback.path == occurrence &&
            playback.sourceGeneration == sourceGeneration &&
            playback.status == 'playing';
        if (!current() || karaokeActive) return;
        final track = tracks.where((t) => t.path == occurrence).firstOrNull;
        if (track == null || track.source.isRemote) return;
        _adopt(await backend.snapshot());
        if (!current()) return;
        _adopt(await backend.transition(
            TransitionMode.original, transitionDurationMs));
        // A newer Stop/Next/off may arrive while the native command is in
        // flight. Restore the preference without ever issuing Play or Pause.
        if (!current()) {
          _adopt(
              await backend.transition(transitionMode, transitionDurationMs));
          return;
        }
        _karaokeInPlace = true;
        karaokeActive = true;
        setKaraokeForeground(_karaokeForeground);
      });

  Future<void> exitKaraoke({bool preservePlayback = false}) => _run(() async {
        if (!preservePlayback) _adopt(await backend.pause());
        if (_karaokeInPlace) {
          _adopt(
              await backend.transition(transitionMode, transitionDurationMs));
        } else if (backend case final KaraokeAudioBackend engine) {
          _adopt(await engine.karaoke(false));
        }
        _karaokeInPlace = false;
        karaokeActive = false;
        sourceTimeline.invalidate();
        _karaokeTimer?.cancel();
        _karaokeTimer = null;
        if (poll) {
          _timer = Timer.periodic(
              const Duration(milliseconds: 250), (_) => pollNow());
        }
      },
          interruptRadio: !preservePlayback,
          transportIntent: preservePlayback && karaokeStarting);
  final bool poll;
  late final CollectionHistoryRecorder listeningHistory;
  Future<void> Function(CollectionListeningRecord record)? onListeningRecord;
  static const maxPendingListeningRecords = 2000;
  final List<CollectionListeningRecord> _listeningRecords = [];
  CollectionListeningRecord? _deliveringListeningRecord;
  int _droppedListeningRecords = 0;
  Future<void>? _listeningDrain;
  int get pendingListeningRecordCount => _listeningRecords.length;
  int get droppedListeningRecordCount => _droppedListeningRecords;
  String? get listeningHistoryWarning => _droppedListeningRecords == 0
      ? null
      : 'Collection history buffer reached its $maxPendingListeningRecords-event '
          'limit. $_droppedListeningRecords history events could not be retained; '
          'recent listening outcomes are retained for retry.';

  void _queueListeningRecord(CollectionListeningRecord record) {
    if (onListeningRecord == null) return;
    if (_listeningRecords.length >= maxPendingListeningRecords) {
      // Retain terminal outcomes before start notifications, and never evict
      // the record currently awaiting its writer's acknowledgement.
      var oldest = _listeningRecords.indexWhere((item) =>
          item.outcome == 'started' &&
          !identical(item, _deliveringListeningRecord));
      if (oldest < 0 && record.outcome != 'started') {
        oldest = _listeningRecords
            .indexWhere((item) => !identical(item, _deliveringListeningRecord));
      }
      if (oldest >= 0) _listeningRecords.removeAt(oldest);
      _droppedListeningRecords++;
      error = listeningHistoryWarning;
      if (oldest < 0) return;
    }
    _listeningRecords.add(record);
  }

  /// Acknowledged records leave the bounded retry buffer. Callers may await a
  /// slow store, but a rejected write must never gate transport or snapshots.
  Future<void> flushListeningHistory() {
    if (_listeningDrain != null) return _listeningDrain!;
    final writer = onListeningRecord;
    if (writer == null || _listeningRecords.isEmpty) return Future.value();
    return _listeningDrain = (() async {
      try {
        while (_listeningRecords.isNotEmpty) {
          final record = _listeningRecords.first;
          _deliveringListeningRecord = record;
          await writer(record);
          _listeningRecords.remove(record);
        }
      } finally {
        _deliveringListeningRecord = null;
        _listeningDrain = null;
      }
    })();
  }

  Future<void> _tryFlushListeningHistory() async {
    try {
      await flushListeningHistory();
    } catch (failure) {
      final warning = listeningHistoryWarning;
      error = 'Could not save collection history: $failure'
          '${warning == null ? '' : '\n$warning'}';
    }
  }

  final Duration errorLifetime;
  final Duration noticeLifetime;
  final List<Duration> radioRetryDelays;
  Timer? _radioRetryTimer;
  int _radioGeneration = 0, _radioAttempts = 0;
  String? _radioPath;
  String? radioConnectionState;
  bool _radioRetryRunning = false;
  bool _radioInitialPending = false;

  // Invalidate at command submission, before the serialized operation runs.
  // A queued retry must never restart a source after a user's Stop/Next/load.
  void _cancelRadioRetry() {
    _radioGeneration++;
    _radioRetryTimer?.cancel();
    _radioRetryTimer = null;
    _radioPath = null;
    _radioInitialPending = false;
    _radioAttempts = 0;
    radioConnectionState = null;
  }

  void _observeRadio() {
    // A failed new radio load can leave the former local/finite source playing.
    // Its polls must not cancel the user's pending radio connection attempt.
    if (_radioInitialPending && _radioPath != null) {
      if (playback.path != _radioPath) return;
      _radioInitialPending = false;
    }
    if (currentIndex < 0 ||
        currentIndex >= tracks.length ||
        !tracks[currentIndex].source.isLive) {
      if (_radioPath != null) _cancelRadioRetry();
      return;
    }
    if (playback.status == 'playing' && playback.error == null) {
      if (_radioPath != playback.path) {
        _cancelRadioRetry();
        _radioPath = playback.path;
      }
      if (_radioRetryTimer == null && !_radioRetryRunning) {
        radioConnectionState = 'Connected';
      }
      // Brief connections do not replenish the retry budget.
      if (playback.positionMs >= 30000) _radioAttempts = 0;
    } else if (_radioPath == playback.path &&
        (playback.error != null || playback.status == 'ended')) {
      _scheduleRadioRetry();
    }
  }

  void _scheduleRadioRetry() {
    if (_disposed ||
        _radioPath == null ||
        _radioRetryTimer != null ||
        _radioRetryRunning) {
      return;
    }
    if (_radioAttempts >= radioRetryDelays.length) {
      radioConnectionState = 'Disconnected · Press Play to retry';
      return;
    }
    final generation = _radioGeneration;
    final path = _radioPath!;
    final delay = radioRetryDelays[_radioAttempts++];
    radioConnectionState = 'Reconnecting in ${delay.inSeconds}s '
        '($_radioAttempts/${radioRetryDelays.length})';
    _radioRetryTimer = Timer(delay, () {
      _radioRetryTimer = null;
      unawaited(_run(() async {
        if (_disposed ||
            generation != _radioGeneration ||
            _radioPath != path ||
            !tracks.any((item) => item.path == path)) {
          return;
        }
        _radioRetryRunning = true;
        var connected = false;
        radioConnectionState =
            'Connecting ($_radioAttempts/${radioRetryDelays.length})';
        _notify();
        try {
          final loaded = await backend.load(path);
          if (generation != _radioGeneration || _disposed) return;
          _adopt(loaded);
          final started = await backend.play();
          if (generation != _radioGeneration || _disposed) return;
          _adopt(started);
          connected = playback.path == path &&
              playback.status == 'playing' &&
              playback.error == null;
        } catch (e) {
          if (generation == _radioGeneration && !_disposed) error = '$e';
        } finally {
          _radioRetryRunning = false;
          if (generation == _radioGeneration && !_disposed) {
            if (!connected) {
              _scheduleRadioRetry();
            } else {
              radioConnectionState = 'Connected';
            }
          }
        }
      }));
    });
  }

  bool get remoteSourcesSupported =>
      backend is! RemoteSourceAudioBackend ||
      (backend as RemoteSourceAudioBackend).supportsRemoteSources;
  String? get remoteSourceUnavailableReason => remoteSourcesSupported
      ? null
      : (backend as RemoteSourceAudioBackend).remoteSourceUnavailableReason;
  bool _playable(TrackItem track) =>
      remoteSourcesSupported || !track.source.isRemote;
  void _requirePlayable(TrackItem track) {
    if (!_playable(track)) {
      throw UnsupportedError(remoteSourceUnavailableReason ??
          'Remote playback is unavailable on this platform.');
    }
  }

  static const extensions = {'.mp3', '.flac', '.wav', '.ogg'};
  List<TrackItem> tracks = [];
  Playback playback = const Playback();
  int currentIndex = -1;
  String? skinPath, _error, latestError, _nativeErrorFingerprint;
  Timer? _errorTimer;
  Timer? _transitionNoticeTimer;
  String? visibleTransitionNotice, latestTransitionNotice;
  String? _nativeTransitionNoticeFingerprint;
  Playback? _nativeTransitionNoticeContext;
  int transitionNoticeRevision = 0;
  String? get error => _error;
  set error(String? value) {
    _errorTimer?.cancel();
    _error = value;
    if (value == null) return;
    latestError = value;
    _errorTimer = Timer(errorLifetime, dismissError);
  }

  bool eqVisible = false,
      playlistVisible = true,
      shuffle = false,
      repeat = false,
      eqEnabled = false;
  double scale = 1,
      playlistHeight = defaultPlaylistHeight,
      playlistWidth = classicPanelWidth,
      preamp = 0;
  TransitionMode transitionMode = TransitionMode.original;
  int transitionDurationMs = 5000;
  List<double> bands = List.filled(10, 0);
  List<EqualizerPreset> eqPresets = [];
  String? activeEqPreset = EqualizerPreset.flatName;
  Timer? _timer, _saveTimer;
  Future<void> _commands = Future.value(), _writes = Future.value();
  int _pending = 0;
  int _commandRevision = 0;
  int _karaokeTransportRevision = 0;

  /// Captured by cancellable preparation before it enters this command lane.
  int get transportRevision => _karaokeTransportRevision;
  int _stateRevision = 0;
  bool _polling = false, _disposed = false;
  bool Function()? _activeAcceptance;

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
    var metadataMigration = false;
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
        playlistHeight = normalizePlaylistHeight(data['playlistHeight']);
        playlistWidth = normalizePlaylistWidth(data['playlistWidth']);
        playback = Playback(
            balance: restoreBalance(data['balance']),
            volume:
                ((data['volume'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 1.0));
        eqEnabled = data['eqEnabled'] == true;
        preamp = ((data['preamp'] as num?)?.toDouble() ?? 0).clamp(-12.0, 12.0);
        final saved = data['bands'];
        if (saved is List && saved.length == 10) {
          final restoredBands = <double>[];
          for (final value in saved) {
            if (value is! num || !value.toDouble().isFinite) {
              restoredBands.clear();
              break;
            }
            restoredBands.add(value.toDouble().clamp(-12.0, 12.0));
          }
          if (restoredBands.length == 10) bands = restoredBands;
        }
        _restoreEqualizerPresets(data['eqPresets']);
        final savedActive = data['activeEqPreset'];
        activeEqPreset = savedActive is String &&
                _presetMatches(savedActive, eqEnabled, preamp, bands)
            ? _canonicalPresetName(savedActive)
            : _matchingPresetName(eqEnabled, preamp, bands);
      }
    } catch (e) {
      error = 'Could not restore player: $e';
    }
    try {
      // Restore before publishing any sources; startup must remain idle.
      final restoredVolume = playback.volume;
      final restoredBalance = playback.balance;
      _adopt(await backend.transition(restoredMode, restoredDuration));
      transitionMode = restoredMode;
      transitionDurationMs = restoredDuration;
      playback = await backend.volume(restoredVolume);
      if (backend case final BalanceAudioBackend balanced) {
        playback = await balanced.balance(restoredBalance);
      }
      playback = await backend.equalizer(eqEnabled, preamp, bands);
      metadataMigration = tracks
          .any((track) => !track.source.isRemote && !track.metadataProbed);
      if (metadataMigration) tracks = await _probeMetadata(tracks);
      await _publishQueue(tracks);
      if (tracks.any((track) => !_playable(track))) {
        error = remoteSourceUnavailableReason;
      }
    } catch (e) {
      error = 'Could not restore player: $e';
    }
    if (poll) {
      _timer =
          Timer.periodic(const Duration(milliseconds: 250), (_) => pollNow());
    }
    _notify();
    if (metadataMigration) scheduleSave();
  }

  void _notify() {
    _stateRevision++;
    if (!_disposed) notifyListeners();
  }

  Future<void> _run(Future<void> Function() operation,
      {bool interruptRadio = false,
      bool transportIntent = false,
      bool Function()? accepts}) {
    if (interruptRadio) _cancelRadioRetry();
    _pending++;
    _commandRevision++;
    final changesTransport = interruptRadio || transportIntent;
    if (changesTransport) _karaokeTransportRevision++;
    final transportRevision = _karaokeTransportRevision;
    sourceTimeline.invalidate();
    if (karaokeActive) _notify();
    return _commands = _commands.then((_) async {
      try {
        if (accepts?.call() == false || _disposed) return;
        _activeAcceptance = () =>
            accepts?.call() != false &&
            (!karaokeActive ||
                !changesTransport ||
                transportRevision == _karaokeTransportRevision);
        error = null;
        await operation();
        // A native prepare/start can complete after a peer is revoked. This
        // lane still owns that completion, so settle it paused before the next
        // local command can run.
        if (_activeAcceptance?.call() == false) {
          _cancelRadioRetry();
          _adopt(await backend.pause());
        }
        await _tryFlushListeningHistory();
      } catch (e) {
        error = e.toString();
      } finally {
        _activeAcceptance = null;
        _pending--;
        _notify();
        scheduleSave();
        if (karaokeActive) unawaited(pollNow());
      }
    });
  }

  Future<void> pollNow() async {
    if (_pending > 0 || _polling || _disposed) return;
    _polling = true;
    final revision = _commandRevision;
    final sent = sourceTimeline.now;
    try {
      final snapshot = await backend.snapshot();
      if (_pending > 0 || _disposed || revision != _commandRevision) return;
      final previous = playback;
      _adopt(snapshot);
      if (karaokeActive) {
        sourceTimeline.accept(
            sentMs: sent,
            receivedMs: sourceTimeline.now,
            generation: snapshot.sourceGeneration,
            positionMs: snapshot.positionMs,
            durationMs: snapshot.durationMs,
            status: snapshot.status,
            advancing: snapshot.sourceAdvancing,
            nativeUncertaintyMs: snapshot.sourceUncertaintyMs,
            tempoPercent: snapshot.practice?.tempoPercent ?? 100,
            loopEndMs: snapshot.practice?.endMs ?? 0,
            hasError: snapshot.error != null);
      }
      final changedTrack = playback.path != previous.path ||
          playback.title != previous.title ||
          playback.durationMs != previous.durationMs;
      if (!karaokeActive ||
          changedTrack ||
          previous.status != playback.status ||
          previous.sourceGeneration != playback.sourceGeneration ||
          previous.error != playback.error ||
          sourceTimeline.now - _lastKaraokeStateMs >= 250) {
        _lastKaraokeStateMs = sourceTimeline.now;
        _notify();
      } else {
        onKaraokeAnchor?.call();
      }
      if (changedTrack) scheduleSave();
      await _tryFlushListeningHistory();
      if (error != null) _notify();
    } catch (e) {
      if (_disposed || revision != _commandRevision) return;
      if (karaokeActive) sourceTimeline.invalidate();
      error = e.toString();
      _notify();
    } finally {
      _polling = false;
    }
  }

  void _adopt(Playback snapshot,
      {String? historyOutcome,
      bool historySeek = false,
      bool historyRestart = false}) {
    playback = snapshot;
    final notice = snapshot.transitionNotice;
    final hasPair = snapshot.transitionOutgoingPath.isNotEmpty ||
        snapshot.transitionIncomingPath.isNotEmpty;
    final previousNotice = _nativeTransitionNoticeContext;
    final continuesPair = !hasPair &&
        previousNotice != null &&
        previousNotice.transitionIncomingPath.isNotEmpty &&
        snapshot.path == previousNotice.transitionIncomingPath &&
        notice == previousNotice.transitionNotice;
    final noticeSource = hasPair
        ? '${snapshot.transitionOutgoingPath}\u0000${snapshot.transitionIncomingPath}'
        : snapshot.path;
    final noticeFingerprint = notice == null || notice.trim().isEmpty
        ? null
        : continuesPair
            ? _nativeTransitionNoticeFingerprint
            : '$noticeSource\u0000$notice';
    if (noticeFingerprint != _nativeTransitionNoticeFingerprint) {
      _transitionNoticeTimer?.cancel();
      visibleTransitionNotice = noticeFingerprint == null ? null : notice;
      if (noticeFingerprint != null) {
        latestTransitionNotice = notice;
        final revision = ++transitionNoticeRevision;
        _transitionNoticeTimer = Timer(noticeLifetime,
            () => dismissTransitionNotice(expectedRevision: revision));
      }
      _nativeTransitionNoticeFingerprint = noticeFingerprint;
      _nativeTransitionNoticeContext =
          noticeFingerprint == null ? null : snapshot;
    }
    final fingerprint = snapshot.error == null
        ? null
        : '${snapshot.path}\u0000${snapshot.error}';
    if (fingerprint != null && fingerprint != _nativeErrorFingerprint) {
      error = snapshot.error;
    }
    _nativeErrorFingerprint = fingerprint;
    if (snapshot.path.isEmpty) {
      _observeListening(snapshot, historyOutcome: historyOutcome);
      return; // Retain the restored, idle selection.
    }
    currentIndex = tracks.indexWhere((track) => track.path == snapshot.path);
    if (currentIndex >= 0) {
      final old = tracks[currentIndex];
      final nativeTitle = old.source.isRemote &&
              (snapshot.title.contains('crossamp-http:') ||
                  snapshot.title.contains('crossamp-live:'))
          ? old.locator
          : snapshot.title;
      final updated = TrackItem.fromSource(
          old.source,
          ((old.source.isRemote &&
                          old.queueId == null &&
                          !old.metadataProbed) ||
                      old.title.isEmpty) &&
                  nativeTitle.isNotEmpty
              ? nativeTitle
              : old.title,
          old.source.isLive
              ? 0
              : old.source.isRemote
                  ? snapshot.durationMs
                  : snapshot.durationMs > 0
                      ? snapshot.durationMs
                      : old.durationMs,
          old.artist,
          old.album,
          old.metadataProbed,
          old.libraryId);
      tracks[currentIndex] = old.queueId == null
          ? updated
          : TrackItem.occurrence(updated, old.queueId);
      playback = snapshot.copyWith(
          title: old.source.isRemote && snapshot.streamTitle?.isNotEmpty == true
              ? '${updated.displayTitle} • ${snapshot.streamTitle}'
              : updated.displayTitle,
          durationMs: updated.durationMs);
    }
    _observeListening(snapshot,
        historyOutcome: historyOutcome,
        historySeek: historySeek,
        historyRestart: historyRestart);
    _observeRadio();
  }

  void _observeListening(Playback snapshot,
      {String? historyOutcome,
      bool historySeek = false,
      bool historyRestart = false}) {
    final selected =
        tracks.where((track) => track.path == snapshot.path).firstOrNull;
    listeningHistory.observe(
        CollectionPlaybackObservation(
            trackId: selected?.libraryId,
            occurrenceId: selected?.queueId ?? selected?.path,
            status: snapshot.status,
            positionMs: snapshot.positionMs,
            durationMs: snapshot.durationMs,
            hasError: snapshot.error != null),
        departure: historyOutcome,
        seek: historySeek,
        restart: historyRestart);
  }

  Future<void> _publishQueue(List<TrackItem> updated,
      {bool? shuffled, bool? repeated}) async {
    if (_radioPath != null && !updated.any((item) => item.path == _radioPath)) {
      _cancelRadioRetry();
    }
    final selectedPath = currentIndex >= 0 && currentIndex < tracks.length
        ? tracks[currentIndex].path
        : null;
    final nextShuffle = shuffled ?? shuffle;
    final nextRepeat = repeated ?? repeat;
    final snapshot = await backend.queue(
        updated.where(_playable).map((track) => track.path).toList(),
        nextShuffle,
        nextRepeat);
    tracks = updated;
    shuffle = nextShuffle;
    repeat = nextRepeat;
    if (snapshot.path.isEmpty) {
      currentIndex = tracks.indexWhere((track) => track.path == selectedPath);
    }
    _adopt(snapshot, historyOutcome: 'changed');
  }

  Future<void> _loadIndex(int index,
      {String historyOutcome = 'changed'}) async {
    if (index < 0 || index >= tracks.length) return;
    _requirePlayable(tracks[index]);
    final path = tracks[index].path;
    final live = tracks[index].source.isLive;
    final generation = _radioGeneration;
    if (live) {
      _radioPath = path;
      _radioInitialPending = true;
    }
    try {
      final loaded = await backend.load(path);
      if (_disposed ||
          _activeAcceptance?.call() == false ||
          (live && generation != _radioGeneration)) {
        return;
      }
      _adopt(loaded, historyOutcome: historyOutcome, historyRestart: true);
      final started = await backend.play();
      if (_disposed || (live && generation != _radioGeneration)) return;
      _adopt(started);
    } catch (_) {
      if (_radioPath == path) _scheduleRadioRetry();
      rethrow;
    }
  }

  Future<void> _loadPlayableFrom(int start,
      {bool wrap = false, int step = 1}) async {
    final count = wrap ? tracks.length : tracks.length - start;
    for (var offset = 0; offset < count; offset++) {
      final index = (start + step * offset) % tracks.length;
      if (_playable(tracks[index])) {
        await _loadIndex(index);
        return;
      }
    }
    if (start >= 0 && start < tracks.length) _requirePlayable(tracks[start]);
  }

  Future<void> playIndex(int index) {
    _cancelRadioRetry();
    return _run(() => _loadIndex(index, historyOutcome: 'skipped'),
        transportIntent: true);
  }

  Future<void> play({bool Function()? accepts}) {
    _cancelRadioRetry();
    return _run(_play, accepts: accepts, transportIntent: true);
  }

  Future<void> playPause({bool Function()? accepts}) {
    _cancelRadioRetry();
    return _run(() async {
      _adopt(await backend.snapshot());
      if (_activeAcceptance?.call() == false) return;
      if (playback.status == 'playing') {
        _adopt(await backend.pause());
      } else {
        await _play();
      }
    }, accepts: accepts, transportIntent: true);
  }

  Future<void> _play() async {
    if (tracks.isEmpty) return;
    _adopt(await backend.snapshot());
    if (_activeAcceptance?.call() == false) return;
    if (playback.path.isEmpty ||
        currentIndex < 0 ||
        !_playable(tracks[currentIndex])) {
      await _loadPlayableFrom(currentIndex < 0 ? 0 : currentIndex, wrap: true);
    } else {
      _requirePlayable(tracks[currentIndex]);
      final live = tracks[currentIndex].source.isLive;
      if (live) {
        _radioPath = tracks[currentIndex].path;
        _radioInitialPending = true;
      }
      final generation = _radioGeneration;
      try {
        final started = await backend.play();
        if (_disposed || (live && generation != _radioGeneration)) return;
        _adopt(started);
      } catch (_) {
        if (generation == _radioGeneration) _scheduleRadioRetry();
        rethrow;
      }
    }
  }

  Future<void> pause({bool Function()? accepts, bool onlyIfPlaying = false}) {
    _cancelRadioRetry();
    return _run(() async {
      _cancelRadioRetry();
      if (onlyIfPlaying && playback.status != 'playing') return;
      _adopt(await backend.pause());
    }, accepts: accepts, transportIntent: true);
  }

  Future<void> stop({bool closing = false, bool Function()? accepts}) {
    _cancelRadioRetry();
    return _run(() async {
      _cancelRadioRetry();
      _adopt(await backend.stop(),
          historyOutcome: closing ? 'closed' : 'stopped');
    }, accepts: accepts, transportIntent: true);
  }

  Future<void> seek(Duration value, {bool Function()? accepts}) =>
      _run(() async {
        if (currentIndex >= 0 &&
            currentIndex < tracks.length &&
            (tracks[currentIndex].source.isLive ||
                (tracks[currentIndex].source.isRemote &&
                    playback.durationMs <= 0))) {
          return;
        }
        // Observe audio before reopening at the seek target. Decoder/seek wait
        // time and the target's position jump are never listening time.
        if (listeningHistory.isRecording && playback.status == 'playing') {
          _adopt(await backend.snapshot());
        }
        if (_activeAcceptance?.call() == false) return;
        listeningHistory.suspendAccounting();
        try {
          _adopt(
              await backend
                  .seek(value.inMilliseconds < 0 ? 0 : value.inMilliseconds),
              historySeek: true);
        } catch (_) {
          _adopt(await backend.snapshot(), historySeek: true);
          rethrow;
        }
      }, accepts: accepts, transportIntent: true);
  Future<void> setVolume(double value, {bool Function()? accepts}) =>
      _run(() async {
        _adopt(await backend.volume(value.clamp(0.0, 1.0)));
      }, accepts: accepts);
  Future<List<AudioOutput>> outputDevices() async {
    if (backend case final OutputAudioBackend output) {
      return output.outputDevices();
    }
    throw StateError('Output selection is unavailable on this platform.');
  }

  String? outputDeviceId;
  Future<void> selectOutput(String? id) => _run(() async {
        if (backend case final OutputAudioBackend output) {
          _adopt(await backend.snapshot());
          listeningHistory.suspendAccounting();
          try {
            _adopt(await output.selectOutput(id), historySeek: true);
            outputDeviceId = id;
          } catch (_) {
            _adopt(await backend.snapshot(), historySeek: true);
            rethrow;
          }
        } else {
          throw StateError('Output selection is unavailable on this platform.');
        }
      }, transportIntent: true);
  Future<void> setBalance(double value, {bool Function()? accepts}) =>
      _run(() async {
        if (!value.isFinite || value < -1 || value > 1) {
          throw ArgumentError(
              'Balance must be between left (-1) and right (1).');
        }
        if (backend case final BalanceAudioBackend balanced) {
          _adopt(await balanced.balance(value));
        } else {
          throw StateError('The audio backend does not support balance.');
        }
      }, accepts: accepts);
  Future<void> next({bool Function()? accepts}) {
    _cancelRadioRetry();
    return _run(() async {
      _cancelRadioRetry();
      if (tracks.any(_playable)) {
        if (!shuffle && currentIndex >= 0 && !_playable(tracks[currentIndex])) {
          await _loadPlayableFrom((currentIndex + 1) % tracks.length,
              wrap: true);
        } else {
          final canAdvance = currentIndex < tracks.length - 1 ||
              repeat ||
              (shuffle && tracks.where(_playable).length > 1);
          _adopt(await backend.next(),
              historyOutcome: 'skipped', historyRestart: canAdvance);
        }
      } else if (tracks.isNotEmpty) {
        _requirePlayable(tracks.first);
      }
    }, accepts: accepts, transportIntent: true);
  }

  Future<void> previous({bool Function()? accepts}) {
    _cancelRadioRetry();
    return _run(() async {
      _cancelRadioRetry();
      if (tracks.any(_playable)) {
        if (!shuffle && currentIndex >= 0 && !_playable(tracks[currentIndex])) {
          await _loadPlayableFrom((currentIndex - 1) % tracks.length,
              wrap: true, step: -1);
        } else {
          _adopt(await backend.previous(),
              historyOutcome: 'skipped', historyRestart: true);
        }
      } else if (tracks.isNotEmpty) {
        _requirePlayable(tracks.first);
      }
    }, accepts: accepts, transportIntent: true);
  }

  /// Metadata comes from a validated, locally installed PCM package.
  Future<void> addKaraokePackage(String path, String title, int frames,
          {required bool Function() accepts}) =>
      _run(() async {
        if (!accepts() || tracks.any((t) => t.locator == path)) return;
        await _publishQueue(
            [...tracks, TrackItem(path, title, frames ~/ 48, '', '', true)]);
      }, accepts: accepts);

  Future<void> addFiles(List<String> paths,
          {bool autoplay = true,
          SourceAddMode? mode,
          bool Function()? accepts}) =>
      _run(() async {
        final action = mode ??
            (autoplay
                ? SourceAddMode.appendAndPlay
                : SourceAddMode.appendKeepState);
        final updated =
            action.replacesQueue ? <TrackItem>[] : List<TrackItem>.of(tracks);
        final start = action == SourceAddMode.playNext
            ? (currentIndex + 1).clamp(0, updated.length)
            : updated.length;
        final existing = updated
            .map((t) => t.source.isRemote
                ? t.source.wire
                : p.normalize(p.absolute(t.locator)))
            .toSet();
        final candidates = <String>[];
        for (final path in paths) {
          final absolute = p.normalize(p.absolute(path));
          if (!extensions.contains(p.extension(absolute).toLowerCase()) ||
              !existing.add(absolute)) {
            continue;
          }
          if (await File(absolute).exists()) {
            candidates.add(absolute);
          }
        }
        if (candidates.isEmpty) {
          error = 'No new supported audio files were found.';
          return;
        }
        final imported = await _probeMetadata([
          for (final path in candidates)
            TrackItem(path, p.basenameWithoutExtension(path))
        ]);
        if (accepts?.call() == false) return;
        if (action.replacesQueue &&
            imported.any((track) => !track.metadataProbed)) {
          error = 'Some selected audio files could not be read. '
              'The current queue was kept.';
          return;
        }
        updated.insertAll(start, imported);
        await _publishQueue(updated,
            shuffled: action == SourceAddMode.playNext ? false : null);
        if (action.startsPlayback) await _loadIndex(start);
      },
          interruptRadio: (mode ??
                  (autoplay
                      ? SourceAddMode.appendAndPlay
                      : SourceAddMode.appendKeepState))
              .startsPlayback);

  Future<void> addSource(MediaSource source,
          {bool autoplay = true, SourceAddMode? mode, String? title}) =>
      _run(() async {
        if (!source.isRemote) {
          throw ArgumentError('Use Open files for local audio.');
        }
        _requirePlayable(TrackItem.fromSource(source, source.locator));
        final action = mode ??
            (autoplay
                ? SourceAddMode.appendAndPlay
                : SourceAddMode.appendKeepState);
        final existing = action.replacesQueue
            ? -1
            : tracks.indexWhere((track) => track.source.wire == source.wire);
        if (existing >= 0) {
          if (action.startsPlayback) await _loadIndex(existing);
          if (action == SourceAddMode.playNext) {
            await _moveNext(existing, expectedPath: tracks[existing].path);
          }
          return;
        }
        final updated = action.replacesQueue ? <TrackItem>[] : [...tracks];
        final index = action == SourceAddMode.playNext
            ? (currentIndex + 1).clamp(0, updated.length)
            : updated.length;
        updated.insert(
            index,
            TrackItem.fromSource(
                source,
                title?.trim().isNotEmpty == true
                    ? title!.trim()
                    : source.locator,
                0,
                '',
                '',
                title?.trim().isNotEmpty == true));
        await _publishQueue(updated,
            shuffled: action == SourceAddMode.playNext ? false : null);
        if (action.startsPlayback) await _loadIndex(index);
      },
          interruptRadio: (mode ??
                  (autoplay
                      ? SourceAddMode.appendAndPlay
                      : SourceAddMode.appendKeepState))
              .startsPlayback);

  Future<List<TrackItem>> _probeMetadata(List<TrackItem> items) async {
    final paths = [
      for (final item in items)
        if (!item.source.isRemote && !item.metadataProbed) item.source.wire
    ];
    if (paths.isEmpty) return items;
    final probed = await backend.probe(paths);
    final byPath = {for (final item in probed) p.normalize(item.path): item};
    return [
      for (final existing in items)
        if (existing.source.isRemote || existing.metadataProbed)
          existing
        else
          _withMetadata(existing, byPath[p.normalize(existing.source.wire)])
    ];
  }

  TrackItem _withMetadata(TrackItem existing, TrackMetadataProbe? item) {
    // A playlist document's explicit display metadata wins over file tags,
    // including restoration. Probe duration/readability without retitling it.
    final taggedTitle =
        existing.queueId != null ? existing.title : item?.title.trim() ?? '';
    final taggedArtist =
        existing.queueId != null ? existing.artist : item?.artist.trim() ?? '';
    final taggedAlbum =
        existing.queueId != null ? existing.album : item?.album.trim() ?? '';
    final updated = TrackItem.fromSource(
        existing.source,
        taggedTitle.isEmpty ? existing.title : taggedTitle,
        (item?.durationMs ?? 0) > 0 ? item!.durationMs : existing.durationMs,
        taggedArtist.isEmpty ? existing.artist : taggedArtist,
        taggedAlbum.isEmpty ? existing.album : taggedAlbum,
        item != null && item.error == null,
        existing.libraryId);
    return existing.queueId == null
        ? updated
        : TrackItem.occurrence(updated, existing.queueId);
  }

  Future<void> addFolder(String path,
      {SourceAddMode? mode, bool Function()? accepts}) async {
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
      if (accepts?.call() == false) return;
      await addFiles(files,
          autoplay: tracks.isEmpty, mode: mode, accepts: accepts);
    } catch (e) {
      error = 'Could not scan folder: $e';
      _notify();
    }
  }

  Future<void> remove(int index) => removeIndices([index]);
  Future<void> removeIndices(List<int> indices,
          {List<String>? expectedPaths, bool Function()? accepts}) =>
      _run(() async {
        if (accepts?.call() == false) return;
        final selected = indices.toSet();
        if (selected.any((i) => i < 0 || i >= tracks.length)) return;
        if (expectedPaths != null &&
            (expectedPaths.length != indices.length ||
                List.generate(indices.length,
                        (i) => tracks[indices[i]].path != expectedPaths[i])
                    .any((v) => v))) {
          return;
        }
        final updated = [
          for (var i = 0; i < tracks.length; i++)
            if (!selected.contains(i)) tracks[i]
        ];
        await _publishQueue(updated);
      }, transportIntent: true);

  Future<void> importTracks(List<TrackItem> imported,
          {required SourceAddMode mode, bool Function()? accepts}) =>
      _run(() async {
        if (accepts?.call() == false) return;
        if (imported.isEmpty) {
          throw const FormatException(
              'The playlist contains no playable entries.');
        }
        // Each imported occurrence has its own queue identity, including repeats.
        final random = Random.secure();
        final items = [
          for (final item in imported)
            TrackItem.occurrence(
                item,
                List.generate(
                    16,
                    (_) => random
                        .nextInt(256)
                        .toRadixString(16)
                        .padLeft(2, '0')).join())
        ];
        final updated = mode.replacesQueue ? <TrackItem>[] : [...tracks];
        if (items.any((item) => item.source.isDeviceStream)) {
          updated.removeWhere((item) => item.source.isDeviceStream);
        }
        final start = mode == SourceAddMode.playNext
            ? (currentIndex + 1).clamp(0, updated.length)
            : updated.length;
        updated.insertAll(start, items);
        await _publishQueue(updated,
            shuffled: mode == SourceAddMode.playNext ? false : null);
        if (mode.startsPlayback && accepts?.call() != false) {
          await _loadPlayableFrom(start);
        }
        if (items.any((track) => !_playable(track))) {
          error = remoteSourceUnavailableReason;
        }
      },
          interruptRadio: mode.startsPlayback,
          // Guard asynchronous load and play as well as queue publication.
          // An append-only import must never pause existing playback.
          accepts: mode.startsPlayback ? accepts : null);

  /// Move an existing occurrence without replacing its identity or playback.
  Future<void> moveNext(int index, {required String expectedPath}) =>
      _run(() => _moveNext(index, expectedPath: expectedPath));

  Future<void> _moveNext(int index, {required String expectedPath}) async {
    if (index < 0 ||
        index >= tracks.length ||
        tracks[index].path != expectedPath ||
        index == currentIndex) {
      return;
    }
    final updated = [...tracks];
    final item = updated.removeAt(index);
    final selected = currentIndex < 0 ? null : tracks[currentIndex].path;
    final anchor =
        selected == null ? -1 : updated.indexWhere((t) => t.path == selected);
    updated.insert(anchor + 1, item);
    await _publishQueue(updated, shuffled: false);
  }

  Future<void> jumpTo(String expectedPath, {bool Function()? accepts}) {
    _cancelRadioRetry();
    return _run(() async {
      final index = tracks.indexWhere((item) => item.path == expectedPath);
      if (index >= 0) await _loadIndex(index, historyOutcome: 'skipped');
    }, accepts: accepts, transportIntent: true);
  }

  /// Capture the actual paused owner position only if the offered queue is
  /// still current. Network preparation time is never guessed as audio time.
  Future<Playback?> departDevice(List<String> expectedPaths,
      {required bool Function() accepts, String? expectedCurrent}) async {
    _cancelRadioRetry();
    Playback? captured;
    await _run(() async {
      if (!listEquals(expectedPaths, tracks.map((t) => t.path).toList())) {
        throw StateError('The queue changed. Send a new handoff.');
      }
      _adopt(await backend.snapshot());
      if (!accepts() || !tracks.any((t) => t.path == playback.path)) return;
      if (expectedCurrent != null && playback.path != expectedCurrent) return;
      final departingPath = playback.path;
      final originalStatus = playback.status;
      if (!['playing', 'paused', 'stopped'].contains(originalStatus)) {
        throw StateError('Wait for playback to finish connecting.');
      }
      if (originalStatus != 'stopped') _adopt(await backend.pause());
      _adopt(await backend.snapshot());
      if (playback.path != departingPath ||
          playback.status !=
              (originalStatus == 'stopped' ? 'stopped' : 'paused') ||
          playback.error != null ||
          (originalStatus == 'playing' &&
              playback.durationMs > 0 &&
              playback.positionMs >= playback.durationMs)) {
        throw StateError('The source could not pause for handoff.');
      }
      if (!accepts()) return;
      listeningHistory.deviceDeparture();
      captured =
          Playback.fromJson({...playback.toJson(), 'status': originalStatus});
    }, accepts: accepts, transportIntent: true);
    return captured;
  }

  // Media3 discovers the finite timeline asynchronously. The decode worker
  // can probe while stopped, so no audio from the start needs to be played.
  Future<void> _waitForDeviceTimeline(
      String path, bool Function() accepts) async {
    final elapsed = Stopwatch()..start();
    var snapshot = playback;
    while (true) {
      if (_disposed || !accepts()) return;
      if (snapshot.path != path ||
          snapshot.error != null ||
          snapshot.status == 'ended' ||
          elapsed.elapsed >= const Duration(seconds: 12)) {
        throw StateError(
            'Cannot resume this stream at the requested position.');
      }
      if (snapshot.durationMs > 0) {
        if (!identical(snapshot, playback)) _adopt(snapshot);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
      if (_disposed || !accepts()) return;
      snapshot = await backend.snapshot();
    }
  }

  /// Stage/seek/play in the existing owner lane, without briefly playing at 0.
  Future<void> resumeDevice(
          List<TrackItem> items, int index, int positionMs, String status,
          {required bool Function() accepts}) =>
      _run(() async {
        if (items.isEmpty ||
            index < 0 ||
            index >= items.length ||
            !['playing', 'paused', 'stopped'].contains(status)) {
          throw const FormatException('Invalid handoff state.');
        }
        final random = Random.secure();
        final queue = [
          for (final item in items)
            TrackItem.occurrence(
                item,
                List.generate(
                    16,
                    (_) => random
                        .nextInt(256)
                        .toRadixString(16)
                        .padLeft(2, '0')).join())
        ];
        await _publishQueue(queue);
        if (!accepts()) return;
        _adopt(await backend.load(queue[index].path), historyRestart: true);
        if (!accepts()) return;
        final source = queue[index].source;
        if (source.isDeviceStream && !source.isLive && positionMs > 0) {
          await _waitForDeviceTimeline(queue[index].path, accepts);
          if (_disposed || !accepts()) return;
        }
        if (!source.isLive && playback.durationMs > 0 && positionMs > 0) {
          listeningHistory.suspendAccounting();
          _adopt(await backend.seek(positionMs.clamp(0, playback.durationMs)),
              historySeek: true);
        }
        if (!accepts()) return;
        if (status != 'stopped') {
          _adopt(
              await (status == 'playing' ? backend.play() : backend.pause()));
        }
      }, accepts: accepts, interruptRadio: true);

  Future<void> clear() => _run(() async {
        await _publishQueue([]);
        currentIndex = -1;
      }, interruptRadio: true);
  Future<void> reorder(int oldIndex, int newIndex,
          {bool Function()? accepts}) =>
      _run(() async {
        if (accepts?.call() == false) return;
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

  void setPlaylistHeight(double value) {
    final next = normalizePlaylistHeight(value);
    if (next == playlistHeight) return;
    playlistHeight = next;
    _notify();
    scheduleSave();
  }

  void setPlaylistSize(double width, double height) {
    playlistWidth = normalizePlaylistWidth(width);
    playlistHeight = normalizePlaylistHeight(height);
    _notify();
    scheduleSave();
  }

  Future<void> toggleShuffle({bool Function()? accepts}) =>
      _run(() => _publishQueue(List<TrackItem>.of(tracks), shuffled: !shuffle),
          accepts: accepts);

  Future<void> toggleRepeat({bool Function()? accepts}) =>
      _run(() => _publishQueue(List<TrackItem>.of(tracks), repeated: !repeat),
          accepts: accepts);

  Future<void> setTransition({TransitionMode? mode, int? durationMs}) =>
      _run(() async {
        final nextMode = mode ?? transitionMode;
        final nextDuration = durationMs ?? transitionDurationMs;
        if (!transitionDurationsMs.contains(nextDuration)) {
          throw ArgumentError(
              'Choose Auto or a transition length of 1, 2, 3, 5, 8 or 10 seconds.');
        }
        final snapshot = await backend.transition(
            _karaokeInPlace ? TransitionMode.original : nextMode, nextDuration);
        // Native errors must not commit a preference that was never applied.
        _adopt(snapshot);
        transitionMode = nextMode;
        transitionDurationMs = nextDuration;
      });

  void dismissError() {
    error = null;
    _notify();
  }

  void dismissTransitionNotice({int? expectedRevision}) {
    if (expectedRevision != null &&
        expectedRevision != transitionNoticeRevision) {
      return;
    }
    _transitionNoticeTimer?.cancel();
    visibleTransitionNotice = null;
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
          bool reset = false,
          bool Function()? accepts}) =>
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
        activeEqPreset =
            _matchingPresetName(nextEnabled, nextPreamp, nextBands);
      }, accepts: accepts);

  Future<void> applyEqualizerPreset(String name) => _run(() async {
        final preset = _presetNamed(name);
        if (preset == null) throw ArgumentError('Unknown EQ preset: $name');
        final nextBands = List<double>.from(preset.bands);
        _adopt(
            await backend.equalizer(preset.enabled, preset.preamp, nextBands));
        eqEnabled = preset.enabled;
        preamp = preset.preamp;
        bands = nextBands;
        activeEqPreset = preset.name;
      });

  Future<void> saveEqualizerPreset(String name, {bool overwrite = false}) =>
      _run(() async {
        final normalized = name.trim();
        if (!EqualizerPreset.isValidName(normalized)) {
          final reserved = normalized.toLowerCase() ==
                  EqualizerPreset.flatName.toLowerCase() ||
              normalized.toLowerCase() ==
                  EqualizerPreset.customName.toLowerCase();
          if (reserved) {
            throw ArgumentError('$normalized is a reserved preset name.');
          }
          throw ArgumentError('Preset names must contain 1 to 64 characters.');
        }
        final reserved = normalized.toLowerCase();
        final existing = eqPresets
            .indexWhere((preset) => preset.name.toLowerCase() == reserved);
        if (existing >= 0 && !overwrite) {
          throw StateError('EQ preset "$normalized" already exists.');
        }
        final preset = EqualizerPreset(
            name: normalized,
            enabled: eqEnabled,
            preamp: preamp,
            bands: List.unmodifiable(List<double>.from(bands)));
        if (existing >= 0) {
          eqPresets[existing] = preset;
        } else {
          eqPresets.add(preset);
          eqPresets.sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        }
        activeEqPreset = preset.name;
      });

  Future<void> deleteEqualizerPreset(String name) => _run(() async {
        final normalized = name.trim().toLowerCase();
        final before = eqPresets.length;
        eqPresets
            .removeWhere((preset) => preset.name.toLowerCase() == normalized);
        if (eqPresets.length == before) {
          throw ArgumentError('Unknown EQ preset: $name');
        }
        activeEqPreset = _matchingPresetName(eqEnabled, preamp, bands);
      });

  void _restoreEqualizerPresets(Object? value) {
    eqPresets = [];
    if (value is! List) return;
    for (final raw in value) {
      final preset = EqualizerPreset.tryFromJson(raw);
      if (preset == null) continue;
      final duplicate = eqPresets.indexWhere((candidate) =>
          candidate.name.toLowerCase() == preset.name.toLowerCase());
      if (duplicate >= 0) {
        eqPresets[duplicate] = preset;
      } else {
        eqPresets.add(preset);
      }
    }
    eqPresets
        .sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  EqualizerPreset? _presetNamed(String name) {
    if (name.toLowerCase() == EqualizerPreset.flatName.toLowerCase()) {
      return EqualizerPreset.flat;
    }
    for (final preset in eqPresets) {
      if (preset.name.toLowerCase() == name.toLowerCase()) return preset;
    }
    return null;
  }

  String? _canonicalPresetName(String name) => _presetNamed(name)?.name;

  bool _presetMatches(
      String name, bool enabled, double preamp, List<double> bands) {
    final preset = _presetNamed(name);
    if (preset == null ||
        preset.enabled != enabled ||
        preset.preamp != preamp) {
      return false;
    }
    if (preset.bands.length != bands.length) return false;
    for (var i = 0; i < bands.length; i++) {
      if (preset.bands[i] != bands[i]) return false;
    }
    return true;
  }

  String? _matchingPresetName(bool enabled, double preamp, List<double> bands) {
    if (_presetMatches(EqualizerPreset.flatName, enabled, preamp, bands)) {
      return EqualizerPreset.flatName;
    }
    for (final preset in eqPresets) {
      if (_presetMatches(preset.name, enabled, preamp, bands)) {
        return preset.name;
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'stateRevision': _stateRevision,
        'tracks': tracks.map((t) => t.toJson()).toList(),
        'currentIndex': currentIndex,
        'playback': playback.toJson(),
        'radioConnectionState': radioConnectionState,
        'skinPath': skinPath,
        'error': error,
        'latestError': latestError,
        'visibleTransitionNotice': visibleTransitionNotice,
        'latestTransitionNotice': latestTransitionNotice,
        'transitionNoticeRevision': transitionNoticeRevision,
        'eqVisible': eqVisible,
        'playlistVisible': playlistVisible,
        'shuffle': shuffle,
        'repeat': repeat,
        'transitionMode': transitionMode.wire,
        'transitionDurationMs': transitionDurationMs,
        'scale': scale,
        'playlistHeight': playlistHeight,
        'playlistWidth': playlistWidth,
        'eqEnabled': eqEnabled,
        'preamp': preamp,
        'bands': bands,
        'eqPresets': eqPresets.map((preset) => preset.toJson()).toList(),
        'activeEqPreset': activeEqPreset,
        'volume': playback.volume,
        'balance': playback.balance,
      };
  void scheduleSave() {
    if (_disposed) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 300), () => save());
  }

  Future<void> save() {
    _saveTimer?.cancel();
    // The local decoder address is a short-lived capability, never a saved URL.
    final durable = tracks.where((t) => !t.source.isDeviceStream).toList();
    final selected = currentIndex >= 0 && currentIndex < tracks.length
        ? durable.indexOf(tracks[currentIndex])
        : -1;
    final contents = jsonEncode(toJson()
      ..['tracks'] = durable.map((t) => t.toJson()).toList()
      ..['currentIndex'] = selected
      ..remove('playback')
      ..remove('radioConnectionState')
      ..remove('stateRevision')
      ..remove('latestError')
      ..remove('visibleTransitionNotice')
      ..remove('latestTransitionNotice')
      ..remove('transitionNoticeRevision')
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
    _cancelRadioRetry();
    _timer?.cancel();
    _karaokeTimer?.cancel();
    _saveTimer?.cancel();
    _errorTimer?.cancel();
    _transitionNoticeTimer?.cancel();
    super.dispose();
  }
}
