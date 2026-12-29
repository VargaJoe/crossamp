// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:ui' as ui;
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'dart:async';
import 'dart:convert';
import 'package:contextual_menu/contextual_menu.dart' as menus;
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'player_controller.dart';
import 'skin_service.dart';
import 'window_layout.dart';
import 'playlist_codec.dart';
import 'visualization_service.dart';
import 'visualization_library.dart';
import 'system_log.dart';
import 'android_runtime.dart';
import 'radio_catalog.dart';
import 'media_library.dart';
import 'collection_history.dart';
import 'media_library_access.dart';
import 'system_controls.dart';
import 'device_link_player.dart';
import 'device_link_feature.dart';
import 'player_feature_host.dart';
import 'android_library.dart';
import 'karaoke/karaoke_repository.dart';
import 'karaoke/lrclib_client.dart';
import 'karaoke/lyrics.dart';
import 'karaoke/remote_anchor.dart';
import 'karaoke/practice.dart';
import 'karaoke/vocal_session.dart';
import 'karaoke/package_session.dart';
import 'karaoke/portable_package.dart';
import 'package:path/path.dart' as path;

/// Every native window has its own engine. Only main owns the audio queue.
class PlayerSession extends ChangeNotifier with WindowListener {
  PlayerSession(
      {required this.kind,
      required this.window,
      required this.rootId,
      required this.owner,
      KaraokeRepository? karaokeRepository,
      LrclibClient? lrclibClient})
      : _karaokeRepository = karaokeRepository,
        _lrclibClient = lrclibClient;
  final String kind, rootId;
  final WindowController? window;
  final PlayerController? owner;
  Future<void> Function(SourceAddMode mode)? onAddStream;
  Future<void> Function()? onChooseSource;
  Future<void> Function()? onVisualizations;
  Future<void> Function()? onOpenMenu;
  Future<void> Function()? onAbout;
  Future<void> Function()? onRadioCenter;
  Future<void> Function()? onMediaLibrary;
  Future<void> Function()? onQueueTools;
  Future<void> Function()? onSystemControls;
  Future<void> Function()? onDeviceLink;
  DeviceLinkPlayer? deviceLink;
  DeviceLinkPlayer ensureDeviceLink() => deviceLink ??= DeviceLinkPlayer(
      player: owner!,
      command: command,
      library: ensureMediaLibrary,
      onRemoteChanged: _remoteChanged,
      inbox: Directory(path.join(owner!.storage.parent.path, 'device-inbox')),
      name: Platform.isAndroid
          ? 'CrossAmp Android'
          : Platform.isLinux
              ? 'CrossAmp Linux'
              : 'CrossAmp Windows');

  bool get controlling => data['remoteName'] != null;
  void _remoteChanged() {
    if (_disposed || _closing) return;
    if (deviceLink?.remote.active == true) {
      unawaited(_vocals?.stop());
      _karaokePackages?.cancel();
    }
    data = _sessionState();
    if (_started) _broadcast();
    _notify();
  }

  SystemControls? systemControls;
  MediaLibrary? mediaLibrary;
  Future<MediaLibrary>? _mediaLibraryLoading;
  int _libraryQueueIntent = 0;
  Future<MediaLibrary> ensureMediaLibrary() {
    return _mediaLibraryLoading ??= (() async {
      if (!isMain) {
        final library = RemoteMediaLibrary(
            request: (op, args) => featureRequest('mediaLibrary', op, args),
            active: () => !_disposed && panelVisible(kind));
        mediaLibrary = library;
        try {
          await library.initialize();
        } catch (_) {
          library.dispose();
          mediaLibrary = null;
          rethrow;
        }
        return library;
      }
      final root = owner!.storage.parent;
      final library = MediaLibrary(
          storage: File(path.join(root.path, 'library.json')),
          access: Platform.isAndroid
              ? SafMediaLibraryAccess()
              : WindowsMediaLibraryAccess(
                  Directory(path.join(root.path, 'library-artwork'))));
      await library.initialize();
      if (_disposed) {
        library.dispose();
        throw StateError('The player session has closed.');
      }
      mediaLibrary = library;
      return library;
    })()
        .catchError((Object error, StackTrace stack) {
      // Failed startup must be retryable when the next confirmed playback
      // record is delivered. The controller retains that record until saved.
      _mediaLibraryLoading = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<void> _recordCollectionListening(
      CollectionListeningRecord record) async {
    try {
      final library = await ensureMediaLibrary();
      await library.recordListening(
          trackId: record.trackId,
          occurrenceId: record.occurrenceId,
          outcome: record.outcome,
          startedAt: record.startedAt,
          endedAt: record.endedAt,
          listenedMs: record.listenedMs);
    } catch (error) {
      systemLog.add('library-history', '$error', level: 'error');
      rethrow;
    }
  }

  Future<void> addLibrarySource() async {
    final library = await ensureMediaLibrary();
    if (Platform.isAndroid) {
      final root = await AndroidLibraryAccess().pickRoot();
      if (root != null) {
        await library.addSource(
            locator: root['id'] as String,
            name: root['name'] as String,
            android: true);
      }
    } else {
      final folder = await FilePicker.platform
          .getDirectoryPath(dialogTitle: 'Choose a music library folder');
      if (folder != null) {
        final canonical = await Directory(folder).resolveSymbolicLinks();
        await library.addSource(
            locator: canonical,
            name: path.basename(canonical).isEmpty
                ? canonical
                : path.basename(canonical),
            android: false);
      }
    }
  }

  Future<void> queueLibraryTracks(List<String> ids, SourceAddMode mode) async {
    final intent = ++_libraryQueueIntent;
    final library = await ensureMediaLibrary();
    final tracks = await library.prepareTracks(ids);
    if (_disposed || _closing || intent != _libraryQueueIntent) return;
    await owner!.importTracks(tracks,
        mode: mode,
        accepts: () =>
            !_disposed && !_closing && intent == _libraryQueueIntent);
    if (owner!.error != null) throw StateError(owner!.error!);
  }

  RadioLibrary? radioLibrary;
  Future<RadioLibrary>? _radioLibraryLoading;
  final Map<String, RadioStation> _radioStations = {};
  String? _lastRadioHistoryPath;

  Future<RadioLibrary> ensureRadioLibrary() {
    return _radioLibraryLoading ??= (() async {
      if (!isMain) {
        final library = RemoteRadioLibrary(
            request: (op, args) => featureRequest('radioCenter', op, args),
            active: () => !_disposed && panelVisible(kind));
        radioLibrary = library;
        try {
          await library.initialize();
        } catch (_) {
          library.dispose();
          radioLibrary = null;
          rethrow;
        }
        return library;
      }
      final library = RadioLibrary(
          File(path.join(owner!.storage.parent.path, 'radio.json')));
      await library.initialize();
      if (_disposed) {
        library.dispose();
        throw StateError('The player session has closed.');
      }
      radioLibrary = library;
      return library;
    })()
        .catchError((Object error, StackTrace stack) {
      _radioLibraryLoading = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  PlayerFeatureHost? _featureHost;
  DeviceLinkFeature? _deviceLinkFeature;
  DeviceLinkFeature get deviceLinkFeature => _deviceLinkFeature ??= isMain
      ? DeviceLinkFeature.local(ensureDeviceLink())
      : DeviceLinkFeature(
          request: (op, args) => featureRequest('deviceLink', op, args),
          isActive: () => !_disposed && panelVisible(kind));

  bool get started => _started;

  Future<void> initializeSystemFeature() async {
    if (isMain) return;
    if (systemControls != null) {
      await systemControls!.initialize();
      return;
    }
    final controls = RemoteSystemControls(
        request: (op, args) => featureRequest('systemControls', op, args),
        active: () => !_disposed && panelVisible(kind));
    systemControls = controls;
    await controls.initialize();
  }

  Future<List<AudioOutput>> outputDevices() async {
    if (isMain) return owner!.outputDevices();
    final result = await featureRequest('systemControls', 'outputs', {});
    return (result['outputs'] as List).map((v) {
      final o = Map<String, dynamic>.from(v as Map);
      return AudioOutput(o['id'] as String, o['name'] as String,
          isDefault: o['isDefault'] == true);
    }).toList();
  }

  /// Only feature-local snapshots cross this lane. Device invitations and large
  /// collections never enter the playback broadcast shared by every window.
  Future<Map<String, dynamic>> featureRequest(String feature, String operation,
      [Map<String, dynamic> arguments = const {}]) async {
    if (_disposed || _closing) {
      throw StateError('The player session has closed.');
    }
    if (isMain) {
      return (_featureHost ??= PlayerFeatureHost(this))
          .handle(feature, operation, arguments);
    }
    final reply = await WindowController.fromWindowId(rootId)
        .invokeMethod<Map>('featureRequest', {
      'kind': kind,
      'id': window!.windowId,
      'feature': feature,
      'operation': operation,
      'arguments': arguments
    });
    if (_disposed || _closing) throw StateError('The component has closed.');
    if (reply == null) {
      throw StateError('The owner did not return feature state.');
    }
    return Map<String, dynamic>.from(reply);
  }

  Future<void> Function(String panel)? onShowMobileAuxiliary;
  VisualizationService? visualizations;
  RemoteKaraokeAnchor? _remoteKaraokeAnchor;
  bool get _usesRemoteKaraokeAnchor =>
      desktop && !isMain && (kind == 'karaoke' || kind == 'karaokeStage');
  KaraokeRepository? _karaokeRepository;
  LrclibClient? _lrclibClient;
  int _lrclibTicket = 0;
  String? _lrclibTrackId;
  final Map<int, LrclibEntry> _lrclibResults = {};
  LrclibEntry? _lrclibPreview;
  KaraokeCancellationToken? _lrclibImportCancellation;
  Future<void> Function()? onKaraokeTestFullscreen;
  Map<String, dynamic> _karaokeFullscreenProof = {};
  Future<void> setKaraokeFullscreen(bool active) async {
    final values = {'kind': kind, 'active': active};
    final Map? result = isMain
        ? await const MethodChannel('crossamp/lifecycle')
            .invokeMethod<Map>('karaokeFullscreen', values)
        : await WindowController.fromWindowId(rootId)
            .invokeMethod<Map>('karaokeFullscreen', values);
    _karaokeFullscreenProof = Map<String, dynamic>.from(result ?? {});
    if (_karaokeFullscreenProof['fullscreen'] != active) {
      throw StateError('Karaoke fullscreen was not applied.');
    }
  }

  KaraokeSong? _karaokeSong;
  String? _karaokeSelection, _karaokeSongPath, _karaokeObservedPath;
  final Map<String, KaraokeSong?> _karaokeSongs = {};
  void _cacheKaraokeSong(String locator, KaraokeSong? song,
      {bool refreshStage = false}) {
    _karaokeSongs.remove(locator);
    _karaokeSongs[locator] = song;
    while (_karaokeSongs.length > 16) {
      final activeLocator = owner?.tracks
          .where((track) => track.path == owner?.playback.path)
          .firstOrNull
          ?.locator;
      final oldest = _karaokeSongs.keys
          .where((key) =>
              key != activeLocator && key != _selectedKaraokeTrack?.locator)
          .firstOrNull;
      if (oldest == null) break;
      _karaokeSongs.remove(oldest);
    }
    if (refreshStage &&
        _karaokeSurfaceVisible &&
        locator == _playingKaraokeTrack?.locator) {
      _stageKaraokeIntent = null;
      unawaited(_reconcileKaraokeStage());
    }
  }

  int _karaokeTicket = 0, _displayDelayMs = 0;
  bool _karaokeBusy = false;
  String? _karaokeError;
  final List<Map<String, dynamic>> karaokePresentations = [];
  Future<void> recordKaraokePresentation(Map<String, dynamic> value) async {
    if (!const bool.fromEnvironment('CROSSAMP_TEST')) return;
    if (!isMain) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('karaokePresented', value);
      return;
    }
    final watch = Stopwatch()..start();
    final actual = await owner!.backend.snapshot();
    if (karaokePresentations.length >= 20000) karaokePresentations.removeAt(0);
    karaokePresentations.add({
      ...value,
      'nativePositionMs': actual.positionMs,
      'nativeGeneration': actual.sourceGeneration,
      'nativeStatus': actual.status,
      'nativeAdvancing': actual.sourceAdvancing,
      'nativeReadRoundTripUs': watch.elapsedMicroseconds,
    });
  }

  KaraokeCancellationToken? _karaokeCancellation;

  Map<String, dynamic> get karaokeSnapshot => Map<String, dynamic>.from(
      data[kind == 'karaokeStage' ? 'karaokeStage' : 'karaoke'] as Map? ?? {});

  Map<String, dynamic> get karaokeStageSnapshot =>
      Map<String, dynamic>.from(data['karaokeStage'] as Map? ?? {});

  /// The embedded mobile stage is a mode, independent of the settings route.
  bool get mobileKaraokeVisible =>
      !desktop && _auxVisible['karaokeStage'] == true;

  // Settings contains a live preview unless the independent stage is detached.
  // Both presentations are consumers of the main player's current recording.
  bool get _karaokeSurfaceVisible =>
      _auxVisible['karaokeStage'] == true || _auxVisible['karaoke'] == true;

  int _stageKaraokeTicket = 0;
  String? _stageKaraokeIntent,
      _stageKaraokeError,
      _stageKaraokeVerifiedIdentity;
  bool _stageKaraokeBusy = false, _stageKaraokeManaged = false;
  KaraokeCancellationToken? _stageKaraokeCancellation;

  Future<void> setMobileKaraokeVisible(bool visible) async {
    if (desktop) return;
    await setKaraokeStageVisible(visible);
  }

  /// Sets the live stage's consumer visibility; desktop window creation and
  /// mobile route composition remain the caller's responsibility.
  Future<void> setKaraokeStageVisible(bool visible) async {
    if (!isMain || owner == null || _disposed) return;
    _stageKaraokeManaged = true;
    _auxVisible['karaokeStage'] = visible;
    await _reconcileKaraokeStage();
    _publishKaraoke();
  }

  TrackItem? get _playingKaraokeTrack => owner?.tracks
      .where((track) => track.path == owner?.playback.path)
      .firstOrNull;

  Future<void> _reconcileKaraokeStage() async {
    if (!isMain || owner == null || _disposed || _closing) return;
    final player = owner!;
    final playback = player.playback;
    final revision = player.transportRevision;
    // A native loop reanchors every pass on the same open recording. Keep
    // its verified sheet and let the display consume the new clock generation.
    final practicing = playback.practice != null;
    final intent = '$_karaokeSurfaceVisible|${playback.path}|'
        '${practicing ? "practice" : playback.sourceGeneration}|${playback.status}|$revision';
    if (intent == _stageKaraokeIntent) return;
    _stageKaraokeIntent = intent;
    final ticket = ++_stageKaraokeTicket;
    _stageKaraokeCancellation?.cancel();
    _stageKaraokeCancellation = null;
    _stageKaraokeBusy = false;
    _stageKaraokeError = null;
    bool current() =>
        !_disposed &&
        !_closing &&
        ticket == _stageKaraokeTicket &&
        _karaokeSurfaceVisible &&
        player.transportRevision == revision &&
        player.playback.path == playback.path &&
        (practicing
            ? player.playback.practice != null
            : player.playback.sourceGeneration == playback.sourceGeneration) &&
        player.playback.status == 'playing';
    Future<void> exit() async {
      if (player.karaokeActive || player.karaokeStarting) {
        await player.exitKaraoke(preservePlayback: true);
      }
    }

    if (!_karaokeSurfaceVisible ||
        playback.status == 'stopped' ||
        playback.path.isEmpty) {
      await exit();
      _publishKaraoke();
      return;
    }
    // Pausing freezes lyrics and retains the transition override. Opening or
    // enabling a stage can never turn a stopped/paused player into Play.
    if (playback.status != 'playing') {
      _publishKaraoke();
      return;
    }
    final track = _playingKaraokeTrack;
    if (track == null || track.source.isRemote) {
      await exit();
      _publishKaraoke();
      return;
    }
    if (practicing &&
        player.karaokeActive &&
        _karaokeSongs[track.locator] != null &&
        _stageKaraokeVerifiedIdentity?.startsWith('${playback.path}|') ==
            true) {
      _publishKaraoke();
      return;
    }
    final cancellation = KaraokeCancellationToken();
    _stageKaraokeCancellation = cancellation;
    _stageKaraokeBusy = true;
    final identity = '${playback.path}|${playback.sourceGeneration}';
    // Clear old recording/source identities before verification, but retain a
    // verified cue during a same-source Pause. The owner announces transport
    // intent before the native pause, which can cancel this lookup immediately.
    if (_stageKaraokeVerifiedIdentity != identity || !player.karaokeActive) {
      _karaokeSongs.remove(track.locator);
    }
    _publishKaraoke();
    try {
      _karaokeRepository ??= KaraokeRepository(
          Directory(path.join(player.storage.parent.path, 'karaoke')));
      final song = await _karaokeRepository!
          .lookup(track.locator, cancellation: cancellation);
      if (!current()) return;
      _stageKaraokeVerifiedIdentity = identity;
      _cacheKaraokeSong(track.locator, song);
      if (!_karaokeBusy && _selectedKaraokeTrack?.locator == track.locator) {
        _karaokeSong = song;
        _karaokeSongPath = track.locator;
      }
      if (song == null) {
        await exit();
      } else {
        await player.activateKaraokeInPlace(track.path,
            sourceGeneration: player.playback.sourceGeneration,
            transportRevision: revision,
            accepts: current);
      }
    } on KaraokeCancelledException {
      // A new transport/toggle owns the stage now.
    } catch (error) {
      if (current()) {
        _stageKaraokeError = '$error';
        await exit();
      }
    } finally {
      if (ticket == _stageKaraokeTicket) {
        _stageKaraokeBusy = false;
        _stageKaraokeCancellation = null;
        _publishKaraoke();
      }
    }
  }

  Future<List<Map<String, dynamic>>> karaokeDisplays() async {
    final values = isMain
        ? await const MethodChannel('crossamp/lifecycle')
            .invokeListMethod<Map>('karaokeDisplays')
        : await WindowController.fromWindowId(rootId)
            .invokeMethod<List>('karaokeDisplays');
    return [
      for (final value in values ?? []) Map<String, dynamic>.from(value as Map)
    ];
  }

  Future<void> moveKaraokeStage(String displayId) async {
    if (isMain) {
      await const MethodChannel('crossamp/lifecycle')
          .invokeMethod<void>('moveKaraokeStage', displayId);
    } else {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('moveKaraokeStage', {'id': displayId});
    }
  }

  TrackItem? get _selectedKaraokeTrack {
    final player = owner;
    if (player == null) return null;
    return player.tracks
            .where((t) => t.path == _karaokeSelection)
            .firstOrNull ??
        (player.currentIndex >= 0 && player.currentIndex < player.tracks.length
            ? player.tracks[player.currentIndex]
            : player.tracks.where((t) => !t.source.isRemote).firstOrNull);
  }

  VocalSession? _vocals;
  PackageSession? _karaokePackages;
  PackageSelection? get _packageSelection {
    final selected = _selectedKaraokeTrack;
    if (selected == null || selected.source.isRemote) return null;
    return (
      id: selected.path,
      path: selected.locator,
      title: selected.displayTitle,
      durationMs: selected.durationMs,
      lyrics: _karaokeSongPath == selected.locator
          ? _karaokeSong?.sheet.originalText
          : null
    );
  }

  Future<void> _activatePackage(PortableSong song) async {
    final player = owner!;
    final locator = song.backing.path;
    _karaokeRepository ??= KaraokeRepository(
        Directory(path.join(player.storage.parent.path, 'karaoke')));
    final repo = _karaokeRepository!;
    final saved = song.lyrics == null
        ? File(path.join(song.backing.parent.path, 'lyrics.lrc'))
        : null;
    if ((song.lyrics != null || (saved != null && await saved.exists())) &&
        await repo.lookup(locator) == null) {
      final bytes = song.lyrics == null
          ? await saved!
              .openRead(0, LyricSheet.maxBytes + 1)
              .fold<List<int>>([], (a, b) => a..addAll(b))
          : utf8.encode(song.lyrics!);
      await repo.importLyrics(locator, bytes, 'lyrics.lrc');
    }
    if (!_localOperator) return;
    if (!player.tracks.any((t) => t.locator == locator)) {
      await player.addKaraokePackage(locator, song.title, song.frames,
          accepts: () => _localOperator);
    }
    if (!_localOperator) return;
    final track = player.tracks.where((t) => t.locator == locator).firstOrNull;
    if (track == null) {
      throw StateError(player.error ?? 'Could not add the backing track.');
    }
    _karaokeSelection = track.path;
    _karaokeObservedPath = track.locator;
    await _refreshKaraokeSong();
  }

  bool get _localOperator =>
      !_closing &&
      !_disposed &&
      !_trayHidden &&
      !_minimized &&
      _auxVisible['karaoke'] == true &&
      deviceLink?.remote.active != true;

  void _openKaraokeTools() {
    if (!(Platform.isWindows || Platform.isAndroid) ||
        !(owner!.backend is NativeAudioBackend ||
            owner!.backend is AndroidAudioBackend)) {
      return;
    }
    _karaokePackages ??= PackageSession(
        root: Directory(path.absolute(owner!.storage.parent.path, 'karaoke')),
        changed: _publishKaraoke,
        activate: _activatePackage,
        allowed: () => _localOperator);
    unawaited(_karaokePackages!.open());
    _vocals ??= VocalSession(
        VocalPort(
            path.absolute(owner!.storage.parent.path, 'karaoke', 'takes')),
        () => _localOperator,
        _publishVocals);
    unawaited(_vocals!.run('refresh'));
  }

  VocalMap get _vocalState => _vocals!.snapshot(
      owner!.playback.status,
      _playingKaraokeTrack?.source.isRemote == false &&
          owner!.playback.durationMs > 0);

  void _publishVocals() {
    if (_disposed ||
        _closing ||
        _auxVisible['karaoke'] != true ||
        deviceLink?.remote.active == true) {
      return;
    }
    final state = _vocalState;
    data = {
      ...data,
      'karaoke': {...karaokeSnapshot, 'vocal': state}
    };
    if (desktop) {
      if (_ready.contains('karaoke')) unawaited(_sendVocalState(state));
    } else {
      _notify();
    }
  }

  Future<void> _sendVocalState(VocalMap state) async {
    try {
      await panels['karaoke']?.invokeMethod('vocalState', state);
    } catch (_) {
      // The operator window has disappeared.
      await _vocals?.stop();
    }
  }

  Map<String, dynamic> _karaokeState({bool stage = false}) {
    final player = owner!;
    final selected = stage ? _playingKaraokeTrack : _selectedKaraokeTrack;
    final song = stage ? _karaokeSongs[selected?.locator] : _karaokeSong;
    Map<String, dynamic> trackData(TrackItem track) => {
          'id': track.path,
          'title': track.displayTitle,
          'searchTitle': track.title,
          'artist': track.artist,
          'album': track.album,
          'locator': track.locator,
          'durationMs': track.durationMs,
        };
    final timeline = player.sourceTimeline.toJson();
    timeline['status'] = player.playback.status;
    if (selected?.path != player.playback.path || !player.karaokeActive) {
      timeline['valid'] = false;
      timeline['advancing'] = false;
    }
    return {
      'active': player.karaokeActive,
      // Keep the hidden review mounted so a temporary controller switch does
      // not discard the operator's unsaved title or lyric edits.
      if (!stage && _karaokePackages != null)
        'packages': _karaokePackages!.snapshot(_packageSelection),
      if (!stage && _vocals != null && deviceLink?.remote.active != true)
        'vocal': _vocalState,
      if (!stage && player.backend is PracticeAudioBackend)
        'practice': {
          'available': selected != null &&
              !selected.source.isRemote &&
              selected.path == player.playback.path &&
              player.playback.durationMs > 0 &&
              const {'playing', 'paused'}.contains(player.playback.status),
          'durationMs': player.playback.durationMs,
          'positionMs': player.playback.positionMs,
          'settings': player.playback.practice?.toJson(),
        },
      'canPlay': player.tracks.isNotEmpty && deviceLink?.remote.active != true,
      'stageDetached': desktop && _auxVisible['karaokeStage'] == true,
      'busy': stage ? _stageKaraokeBusy : _karaokeBusy,
      // Diagnostics belong to the operator. The stage can be projected publicly.
      'error':
          stage ? null : (_karaokeError ?? _stageKaraokeError ?? player.error),
      if (stage && song == null)
        'fallback': selected == null || player.playback.status != 'playing'
            ? 'Ready when you are'
            : _stageKaraokeBusy
                ? 'Enjoy the music'
                : 'No lyrics for this song',
      'selectedId': selected?.path,
      'track': selected == null ? null : trackData(selected),
      'tracks': [
        for (final t in player.tracks)
          if (!t.source.isRemote) trackData(t)
      ],
      'song': song != null && (stage || _karaokeSongPath == selected?.locator)
          ? {...song.toJson(), 'trackId': selected?.path}
          : null,
      'timeline': timeline,
      'displayDelayMs': _displayDelayMs,
      'nextTitle': player.currentIndex >= 0 &&
              player.currentIndex + 1 < player.tracks.length
          ? player.tracks[player.currentIndex + 1].displayTitle
          : '',
    };
  }

  void _publishKaraoke() {
    if (_disposed || !isMain) return;
    data = _sessionState();
    _broadcast();
    _notify();
  }

  void _cancelKaraokeWork() {
    _cancelLrclibWork();
    _karaokeTicket++;
    _karaokeCancellation?.cancel();
    _karaokeCancellation = null;
    _karaokeBusy = false;
  }

  void _cancelLrclibWork({bool clearResults = true}) {
    _lrclibTicket++;
    _lrclibClient?.cancel();
    _lrclibImportCancellation?.cancel();
    _lrclibImportCancellation = null;
    if (clearResults) {
      _lrclibTrackId = null;
      _lrclibResults.clear();
    }
    _lrclibPreview = null;
  }

  TrackItem _requireLyricsTrack(String trackId, {bool editing = false}) {
    if (controlling) {
      throw StateError('Return to the local player to work on lyrics.');
    }
    final track = _selectedKaraokeTrack;
    if (_disposed ||
        _closing ||
        track == null ||
        track.source.isRemote ||
        track.path != trackId ||
        _auxVisible['karaoke'] != true) {
      throw StateError(editing
          ? 'The selected recording changed. Reopen the editor.'
          : 'The selected recording changed. Open lyrics search again.');
    }
    return track;
  }

  Map<String, dynamic> _lrclibMetadata(LrclibEntry entry) => {
        'id': entry.id,
        'trackName': entry.trackName,
        'artistName': entry.artistName,
        'albumName': entry.albumName,
        'duration': entry.duration,
        'instrumental': entry.instrumental,
        'hasSyncedLyrics': entry.hasSyncedLyrics,
        'hasPlainLyrics': entry.hasPlainLyrics,
      };

  /// Only a user-submitted query is sent; recording bytes and locators remain local.
  Future<List<Map<String, dynamic>>> searchKaraokeLyrics(
      String trackId, String query) async {
    if (!isMain) {
      final values = await WindowController.fromWindowId(rootId)
          .invokeMethod<List>(
              'lrclibSearch', {'trackId': trackId, 'query': query});
      return [
        for (final value in values ?? [])
          Map<String, dynamic>.from(value as Map)
      ];
    }
    _requireLyricsTrack(trackId);
    _cancelLrclibWork();
    _lrclibTrackId = trackId;
    final ticket = _lrclibTicket;
    final results = await (_lrclibClient ??= LrclibClient()).search(query);
    _requireLyricsTrack(trackId);
    if (ticket != _lrclibTicket) {
      throw StateError('Lyrics search was cancelled.');
    }
    _lrclibResults
        .addEntries(results.map((entry) => MapEntry(entry.id, entry)));
    return results.map(_lrclibMetadata).toList();
  }

  Future<Map<String, dynamic>> previewKaraokeLyrics(
      String trackId, int id) async {
    if (!isMain) {
      final value = await WindowController.fromWindowId(rootId)
          .invokeMethod<Map>('lrclibPreview', {'trackId': trackId, 'id': id});
      return Map<String, dynamic>.from(value ?? {});
    }
    _requireLyricsTrack(trackId);
    if (_karaokeBusy) {
      throw StateError(
          'Wait for lyrics to finish saving before choosing another preview.');
    }
    final entry = _lrclibResults[id];
    if (_lrclibTrackId != trackId || entry == null) {
      throw StateError('Search for this recording before choosing lyrics.');
    }
    final ticket = ++_lrclibTicket;
    _lrclibClient!.cancel();
    // Search already downloads complete validated lyric records. Preview that
    // exact bounded snapshot, without adding a second provider request.
    _lrclibPreview = entry;
    return {
      ..._lrclibMetadata(entry),
      'syncedLyrics': entry.syncedLyrics,
      'plainLyrics': entry.plainLyrics,
      'ticket': ticket
    };
  }

  Future<void> cancelKaraokeLyricsSearch(String trackId) async {
    if (!isMain) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('lrclibCancel', {'trackId': trackId});
    } else if (_lrclibTrackId == trackId) {
      // Keep bounded result IDs so Cancel can be followed by selecting again.
      // Closing/changing the recording or a new Search clears them entirely.
      _cancelLrclibWork(clearResults: false);
    }
  }

  /// Accepts the exact previewed content into the existing immutable local store.
  /// This never issues a playback command or overwrites the user's music file.
  Future<void> saveKaraokeLyrics(String trackId, int id, int previewTicket,
      {bool plain = false}) async {
    if (!isMain) {
      await WindowController.fromWindowId(rootId).invokeMethod('lrclibSave', {
        'trackId': trackId,
        'id': id,
        'ticket': previewTicket,
        'plain': plain,
      });
      return;
    }
    final selected = _requireLyricsTrack(trackId);
    final entry = _lrclibPreview;
    if (_karaokeBusy ||
        _lrclibTrackId != trackId ||
        previewTicket != _lrclibTicket ||
        entry == null ||
        entry.id != id) {
      throw StateError('Lyrics preview changed. Select the result again.');
    }
    final text = plain ? entry.plainLyrics : entry.syncedLyrics;
    if (entry.instrumental || text == null || text.trim().isEmpty) {
      throw const FormatException(
          'This result has no lyrics in the selected format.');
    }
    final bytes = utf8.encode(text);
    if (!plain && !LyricSheet.parse(bytes).timed) {
      throw const FormatException(
          'This result has no valid LRC timestamps. Choose untimed lyrics or another result.');
    }
    final cancellation = KaraokeCancellationToken();
    final ticket = _karaokeTicket;
    _lrclibImportCancellation = cancellation;
    _karaokeCancellation = cancellation;
    _karaokeBusy = true;
    _karaokeError = null;
    _publishKaraoke();
    try {
      _karaokeRepository ??= KaraokeRepository(
          Directory(path.join(owner!.storage.parent.path, 'karaoke')));
      final song = await _karaokeRepository!.importLyrics(
          selected.locator, bytes, 'LRCLIB-$id.${plain ? 'txt' : 'lrc'}',
          cancellation: cancellation);
      if (_disposed ||
          ticket != _karaokeTicket ||
          previewTicket != _lrclibTicket) {
        throw const KaraokeCancelledException();
      }
      _karaokeSong = song;
      _cacheKaraokeSong(selected.locator, song, refreshStage: true);
      _karaokeSongPath = selected.locator;
    } on KaraokeCancelledException {
      rethrow;
    } catch (error) {
      if (ticket == _karaokeTicket) _karaokeError = '$error';
      rethrow;
    } finally {
      if (identical(_lrclibImportCancellation, cancellation)) {
        _lrclibImportCancellation = null;
      }
      if (ticket == _karaokeTicket) {
        _karaokeBusy = false;
        _publishKaraoke();
      }
    }
  }

  /// Sample only on a tap. This also works before the recording has lyrics
  /// and the stage starts publishing clock anchors.
  Future<int> lyricStamp(String trackId) async {
    if (!isMain) {
      return await WindowController.fromWindowId(rootId)
          .invokeMethod('lyricStamp', {'trackId': trackId}) as int;
    }
    _requireLyricsTrack(trackId, editing: true);
    final player = owner!;
    final revision = player.transportRevision;
    final before = player.playback;
    if (before.path != trackId || before.status == 'stopped') {
      throw StateError('Play this recording before stamping a line.');
    }
    final snapshot = await player.backend
        .snapshot()
        .timeout(const Duration(milliseconds: 250));
    _requireLyricsTrack(trackId, editing: true);
    if (revision != player.transportRevision ||
        player.playback.path != trackId ||
        snapshot.path != trackId ||
        snapshot.sourceGeneration != before.sourceGeneration ||
        snapshot.sourceGeneration != player.playback.sourceGeneration ||
        snapshot.error != null ||
        snapshot.positionMs < 0 ||
        (snapshot.status != 'playing' && snapshot.status != 'paused')) {
      throw StateError('Playback changed. Try stamping the line again.');
    }
    return snapshot.positionMs;
  }

  Future<void> saveLyricDraft(String trackId, String text,
      {required String? recordingId, required String? assetId}) async {
    if (!isMain) {
      await WindowController.fromWindowId(rootId).invokeMethod(
          'saveLyricDraft', {
        'trackId': trackId,
        'text': text,
        'recordingId': recordingId,
        'assetId': assetId
      });
      return;
    }
    final selected = _requireLyricsTrack(trackId, editing: true);
    if (_karaokeBusy ||
        _karaokeSong?.assetId != assetId ||
        _karaokeSong?.recordingId != recordingId) {
      throw StateError('The lyrics changed. Reopen the editor.');
    }
    final ticket = _karaokeTicket;
    final cancellation = KaraokeCancellationToken();
    _karaokeCancellation = cancellation;
    _karaokeBusy = true;
    _karaokeError = null;
    _publishKaraoke();
    try {
      _karaokeRepository ??= KaraokeRepository(
          Directory(path.join(owner!.storage.parent.path, 'karaoke')));
      final song = await _karaokeRepository!.saveEditedLyrics(
          selected.locator, text,
          recordingId: recordingId,
          assetId: assetId,
          cancellation: cancellation);
      if (_disposed || ticket != _karaokeTicket) {
        throw const KaraokeCancelledException();
      }
      _karaokeSong = song;
      _karaokeSongPath = selected.locator;
      for (final entry in _karaokeSongs.entries.toList()) {
        if (entry.value?.recordingId == song.recordingId) {
          _karaokeSongs[entry.key] = song;
        }
      }
      _cacheKaraokeSong(selected.locator, song, refreshStage: true);
    } finally {
      if (ticket == _karaokeTicket) {
        _karaokeCancellation = null;
        _karaokeBusy = false;
        _publishKaraoke();
      }
    }
  }

  Future<void> _refreshKaraokeSong() async {
    if (!isMain) return;
    final selected = _selectedKaraokeTrack;
    _cancelKaraokeWork();
    _karaokeSong = null;
    _karaokeSongPath = null;
    _karaokeError = null;
    if (selected == null || selected.source.isRemote) {
      _publishKaraoke();
      return;
    }
    // Preparation owns its own cancellable lookup. It must not erase the live
    // stage cache: another selection/close can cancel this result permanently.
    // The stage independently verifies each playback identity before display.
    final ticket = _karaokeTicket;
    final cancellation = KaraokeCancellationToken();
    _karaokeCancellation = cancellation;
    _karaokeBusy = true;
    _publishKaraoke();
    try {
      _karaokeRepository ??= KaraokeRepository(
          Directory(path.join(owner!.storage.parent.path, 'karaoke')));
      final song = await _karaokeRepository!
          .lookup(selected.locator, cancellation: cancellation);
      if (_disposed || ticket != _karaokeTicket) return;
      _karaokeSong = song;
      _cacheKaraokeSong(selected.locator, song, refreshStage: true);
      _karaokeSongPath = selected.locator;
    } catch (error) {
      if (ticket == _karaokeTicket) _karaokeError = '$error';
    } finally {
      if (ticket == _karaokeTicket) {
        _karaokeBusy = false;
        _publishKaraoke();
      }
    }
  }

  Future<void> karaokeAction(String op, Map<String, dynamic> args) =>
      command('karaokeAction', {'action': op, 'values': args});

  Future<void> _karaokeAction(String op, Map<String, dynamic> args) async {
    // A window can still display local queue indices when the main player
    // has just become a controller. Never route those actions to the peer.
    if (controlling &&
        !(op == 'vocal' && args['op'] == 'disable') &&
        !(op == 'package' && args['op'] == 'cancel')) {
      return;
    }
    if (op == 'package') {
      await _karaokePackages?.run(
          args['op'] as String,
          Map<String, dynamic>.from(args['values'] as Map? ?? {}),
          _packageSelection);
      return;
    }
    if (op == 'vocal') {
      await _vocals?.run(
          args['op'] as String, VocalMap.from(args['values'] as Map? ?? {}));
      return;
    }
    if (op == 'practice') {
      final selected = _selectedKaraokeTrack;
      if (selected == null ||
          selected.source.isRemote ||
          selected.path != args['id'] ||
          selected.path != owner!.playback.path) {
        throw StateError('Select the recording playing on this device.');
      }
      await owner!.setPractice(selected.path, Practice.fromJson(args));
      _publishKaraoke();
      return;
    }
    if (op == 'chooseTrack') {
      _karaokeSelection = args['id'] as String?;
      _karaokeObservedPath = _selectedKaraokeTrack?.locator;
      await _refreshKaraokeSong();
    } else if (op == 'import') {
      await _importKaraokeLyrics();
    } else if (op == 'editorPlayPause') {
      final track =
          _requireLyricsTrack(args['trackId'] as String, editing: true);
      if (owner!.playback.path == track.path &&
          owner!.playback.status == 'playing') {
        await command('pause');
      } else {
        await _karaokeAction('start', const {});
      }
    } else if (op == 'start') {
      final selected = _selectedKaraokeTrack;
      if (selected == null || selected.source.isRemote) return;
      // This is an ordinary transport action. A lyric association is optional;
      // it never pauses the song to enter a separate karaoke playback mode.
      if (!_karaokeSurfaceVisible) await showAuxiliary('karaokeStage');
      if (_disposed || _closing || controlling) return;
      _stageKaraokeManaged = true;
      if (owner!.playback.path == selected.path) {
        if (owner!.playback.status != 'playing') await command('play');
      } else {
        await command('playIndex', {'index': owner!.tracks.indexOf(selected)});
      }
      await _reconcileKaraokeStage();
      _publishKaraoke();
    } else if (op == 'exit') {
      // Older auxiliary engines may still send Exit; closing the stage is now
      // the enable/disable action and must preserve the main player's transport.
      await _hideAuxiliary('karaokeStage');
    } else if (op == 'delay') {
      final song = _karaokeSong;
      if (song == null || _karaokeBusy) return;
      final ticket = _karaokeTicket;
      final locator = _karaokeSongPath;
      final updated = await _karaokeRepository!
          .setDelay(song.recordingId, (args['value'] as num).toInt());
      for (final entry in _karaokeSongs.entries.toList()) {
        if (entry.value?.recordingId == updated.recordingId) {
          _karaokeSongs[entry.key] = updated;
        }
      }
      if (ticket == _karaokeTicket && locator == _karaokeSongPath) {
        _karaokeSong = updated;
        _publishKaraoke();
      }
    } else if (op == 'displayDelay') {
      _displayDelayMs = ((args['value'] as num).toInt() / 50).round() * 50;
      _displayDelayMs = _displayDelayMs.clamp(-10000, 10000);
      _publishKaraoke();
    } else if (op == 'stage') {
      await showAuxiliary(desktop ? 'karaokeStage' : 'karaoke');
    } else if (op == 'attachStage') {
      await _hideAuxiliary('karaokeStage');
    } else if (const {'playPause', 'stop', 'next', 'previous'}.contains(op)) {
      await command(op);
    } else if (op == 'seek') {
      await command('seek', {'ms': args['positionMs']});
    }
  }

  Future<void> _importKaraokeLyrics() async {
    final selected = _selectedKaraokeTrack;
    if (selected == null || selected.source.isRemote || _karaokeBusy) return;
    final ticket = _karaokeTicket;
    String? source, managedRoot;
    try {
      if (Platform.isAndroid) {
        final selection = await AndroidRuntime.pick('lyrics');
        source = AndroidRuntime.paths(selection).firstOrNull;
        managedRoot = selection?['root'] as String?;
      } else {
        final selection = await FilePicker.platform.pickFiles(
            type: FileType.custom, allowedExtensions: ['lrc', 'txt']);
        source = selection?.files.firstOrNull?.path;
      }
      if (source == null || ticket != _karaokeTicket || _disposed) return;
      _karaokeBusy = true;
      _karaokeError = null;
      final cancellation = KaraokeCancellationToken();
      _karaokeCancellation = cancellation;
      _publishKaraoke();
      final bytes = await File(source)
          .openRead(0, 1024 * 1024 + 1)
          .fold<List<int>>([], (all, chunk) => all..addAll(chunk));
      if (ticket != _karaokeTicket || _disposed) return;
      _karaokeRepository ??= KaraokeRepository(
          Directory(path.join(owner!.storage.parent.path, 'karaoke')));
      final song = await _karaokeRepository!.importLyrics(
          selected.locator, bytes, path.basename(source),
          cancellation: cancellation);
      if (ticket != _karaokeTicket || _disposed) return;
      _karaokeSong = song;
      _cacheKaraokeSong(selected.locator, song, refreshStage: true);
      _karaokeSongPath = selected.locator;
    } catch (error) {
      if (ticket == _karaokeTicket) _karaokeError = '$error';
    } finally {
      // Only a new SAF-owned staging directory is disposable; user files stay intact.
      if (managedRoot != null &&
          source != null &&
          path.dirname(source) == managedRoot) {
        await Directory(managedRoot).delete(recursive: true);
      }
      if (ticket == _karaokeTicket) {
        _karaokeBusy = false;
        _publishKaraoke();
      }
    }
  }

  final SystemLog systemLog = SystemLog();
  static const auxiliaryKinds = [
    'visualization',
    'visualizationSettings',
    'karaoke',
    'karaokeStage',
    'systemLogs',
    'radioCenter',
    'mediaLibrary',
    'queueTools',
    'systemControls',
    'deviceLink',
    'about',
  ];
  final Map<String, bool> _auxVisible = {};
  final Map<String, Size> _auxSizes = {};
  final Map<String, Completer<void>> _panelReady = {};
  final Set<String> _raiseRequested = {};
  String _lastPlayback = '', _lastVisual = '';
  String? _loggedPlayerError, _loggedTransition;
  String _loggedEq = '', _loggedBalance = '';
  bool get auxiliary => auxiliaryKinds.contains(kind);
  bool panelVisible(String panel) =>
      panel == 'main' ||
      (panel == 'equalizer'
          ? flag('eqVisible')
          : panel == 'playlist'
              ? flag('playlistVisible')
              : _auxVisible[panel] == true);
  Map<String, dynamic> get visualizationSnapshot =>
      Map<String, dynamic>.from(data['visualizations'] as Map? ?? {});
  List<Map<String, dynamic>> get logEntries =>
      (data['systemLogs'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
  static Size minimumAuxiliarySize(String panel) =>
      panel == 'visualization' ? const Size(275, 160) : const Size(400, 220);
  Size panelSize(String panel) {
    final size = _auxSizes[panel] ??
        (panel == 'visualization'
            ? Size(visualizations?.width.toDouble() ?? 640,
                visualizations?.height.toDouble() ?? 420)
            : const Size(550, 460));
    final minimum = minimumAuxiliarySize(panel);
    return Size(size.width.clamp(minimum.width, 4096),
        size.height.clamp(minimum.height, 4096));
  }

  /// Snapshot actual visible peer geometry once at the start of a resize.
  Future<List<Rect>> resizeTargets() async {
    if (!isMain) {
      final result = await WindowController.fromWindowId(rootId)
          .invokeMethod('resizeTargets', {'kind': kind});
      return (result as List)
          .map((e) => _rect(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return _readResizeTargets(kind);
  }

  Future<List<Rect>> _readResizeTargets(String resizing) async {
    final targets = <Rect>[];
    if (resizing != 'main' && await windowManager.isVisible()) {
      targets.add(await windowManager.getBounds());
    }
    for (final entry in panels.entries.toList()) {
      if (entry.key == resizing ||
          !_presentable.contains(entry.key) ||
          !panelVisible(entry.key)) {
        continue;
      }
      final bounds = Map<String, dynamic>.from(
          await entry.value.invokeMethod('bounds') as Map);
      if (bounds['visible'] == true) targets.add(_rect(bounds));
    }
    return targets;
  }

  Future<SourceAddMode?> Function()? onChooseAddMode;
  Future<void> Function(String message)? onShowMessage;
  final Map<String, WindowController> panels = {};
  final Map<String, Rect> frames = {};
  final Set<String> _ready = {}, _creating = {};
  final Set<String> _presentable = {};
  final Map<String, bool> _visibility = {};
  bool _minimized = false;
  bool _trayHidden = false;
  Map<String, dynamic> data = {};
  final GlobalKey captureKey = GlobalKey();
  SkinImageCache? skin;
  String? _skinError;
  Timer? _skinErrorTimer;
  String? get skinError => _skinError;
  set skinError(String? value) {
    _skinErrorTimer?.cancel();
    _skinError = value;
    if (value != null) {
      _skinErrorTimer = Timer(const Duration(seconds: 12), () {
        _skinError = null;
        _notify();
      });
    }
  }

  bool loadingSkin = false, shaded = false, remaining = false;
  String? _loadedPath, _requestedPath, _failedPath;
  int _skinTicket = 0;
  int _stateRevision = -1;
  int _sessionRevision = 0, _appliedSessionRevision = -1;
  double _appliedScale = 0;
  Size? _appliedPlaylistSize;
  int _dialogDepth = 0;
  Timer? _moveTimer, _resizeTimer;
  Offset? _playlistResizeOrigin, _playlistResizePendingPointer;
  Size? _playlistResizeInitialSize;
  Rect? _playlistResizeBounds;
  List<Rect> _playlistResizeTargets = const [];
  double _playlistResizeScale = 1;
  int _playlistResizeTicket = 0;
  Future<void>? _playlistResizeStarting,
      _playlistResizeApplying,
      _playlistResizeEnding;
  Future<void> _playlistGeometryWrites = Future<void>.value();
  int _playlistGeometryDepth = 0;
  int _mobileDialogDepth = 0;
  bool _mobileVisualizationVisible = false;
  Size? _mobileViewport;
  Timer? _mobileViewportTimer;
  bool _disposed = false,
      _started = false,
      _closing = false,
      _movingGroup = false;
  DateTime _ignoreMovesUntil = DateTime(0);
  bool get minimized => _minimized;
  bool get hiddenToTray => _trayHidden;
  bool get desktop => window != null;
  bool get isMain => kind == 'main';
  double get scale => (data['scale'] as num?)?.toDouble() ?? 1;
  double get playlistHeight => normalizePlaylistHeight(data['playlistHeight']);
  double get playlistWidth => normalizePlaylistWidth(data['playlistWidth']);
  Playback get playback => Playback.fromJson(
      Map<String, dynamic>.from(data['playback'] as Map? ?? {}));
  List<TrackItem> get tracks => (data['tracks'] as List? ?? [])
      .map((e) => TrackItem.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
  List<String> get eqPresetNames {
    final names = <String>[];
    for (final value in data['eqPresets'] as List? ?? const []) {
      if (value is Map && value['name'] is String) {
        names.add(value['name'] as String);
      }
    }
    return names;
  }

  String get activeEqPreset =>
      data['activeEqPreset'] as String? ?? EqualizerPreset.customName;
  bool flag(String key) => data[key] == true;
  int get currentIndex => (data['currentIndex'] as num?)?.toInt() ?? -1;
  TrackItem? get currentTrack {
    final items = tracks;
    final index = currentIndex;
    return index >= 0 && index < items.length ? items[index] : null;
  }

  TransitionMode get transitionMode =>
      TransitionMode.parse(data['transitionMode']);
  int get transitionDurationMs =>
      restoreTransitionDuration(data['transitionDurationMs']);
  String get transitionStatus {
    if (data['karaokeActive'] == true) {
      return 'Karaoke uses Original transitions. Saved preference: ${transitionMode.label}.';
    }
    final current = playback;
    final setting = transitionMode == TransitionMode.original
        ? transitionMode.label
        : '${transitionMode.label} • ${transitionDurationMs == 0 ? 'Auto' : '${transitionDurationMs ~/ 1000} s'}';
    final description =
        transitionDurationMs == 0 && transitionMode != TransitionMode.original
            ? '${transitionMode.description} $autoTransitionDescription'
            : transitionMode.description;
    final notice = current.transitionNotice;
    if (notice != null && notice.isNotEmpty) {
      return '$setting. $notice $description';
    }
    if (current.transitionPhase == 'overlapping') {
      final progress = current.transitionProgress.isFinite
          ? (current.transitionProgress.clamp(0.0, 1.0) * 100).round()
          : 0;
      return '$setting. Transition $progress%. $description';
    }
    return '$setting. $description';
  }

  Size get logicalSize => auxiliary
      ? panelSize(kind)
      : Size(
          kind == 'playlist' ? playlistWidth : classicPanelWidth,
          shaded
              ? 14
              : kind == 'playlist'
                  ? playlistHeight
                  : classicPanelHeight);

  Future<void> start() async {
    if (desktop) {
      await window!.setWindowMethodHandler(_handleMethod);
      windowManager.addListener(this);
    }
    if (isMain) {
      // Attach before initialization and user commands. History delivery waits
      // for collection startup instead of dropping early playback events.
      owner!.onListeningRecord = _recordCollectionListening;
      owner!.onKaraokeAnchor = _karaokeAnchorChanged;
      await owner!.initialize();
      unawaited(ensureRadioLibrary().then((_) {
        if (!_disposed) _ownerChanged();
      }).catchError((Object error) {
        if (!_disposed) systemLog.add('radio', '$error', level: 'error');
      }));
      unawaited(
          ensureMediaLibrary().then<void>((_) {}, onError: (Object error) {
        if (!_disposed) systemLog.add('library', '$error', level: 'error');
      }));
      if (_disposed) return;
      if ((desktop && (Platform.isWindows || _linuxVisualizations)) ||
          Platform.isAndroid) {
        // Android's app-owned support path can have a storage alias. The
        // library deliberately rejects noncanonical paths, so normalize this
        // trusted base before constructing its managed roots. User-selected
        // files keep the library's existing link/containment checks.
        final support = Platform.isAndroid
            ? Directory(await owner!.storage.parent.resolveSymbolicLinks())
            : owner!.storage.parent;
        final bundled = Platform.isAndroid
            ? await _androidBundledPresets(support)
            : Directory(path.join(path.dirname(Platform.resolvedExecutable),
                'data', 'visualizations', 'presets'));
        visualizations = VisualizationService(
            storage: File(path.join(support.path, 'visualizations.json')),
            library: VisualizationLibrary(
                root: Directory(
                    path.join(support.path, 'visualizations', 'imports')),
                bundledDirectory: bundled));
        visualizations!.onError = owner!.reportError;
        visualizations!.beforeOpen = _prepareVisualization;
        await visualizations!.initialize();
        if (!desktop) await visualizations!.suspend(true);
        visualizations!.addListener(_visualizationChanged);
      }
      owner!.addListener(_ownerChanged);
      if (Platform.isAndroid) AndroidRuntime.bind(command);
      if (Platform.isWindows || Platform.isAndroid) {
        systemControls = SystemControls(
            storage: File(
                path.join(owner!.storage.parent.path, 'system-controls.json')),
            command: command);
        await systemControls!.initialize();
      }
      systemLog.add('system', 'CrossAmp started.');
      data = _sessionState();
      await _applyState(data);
      if (desktop) frames['main'] = await windowManager.getBounds();
      _started = true;
      await _syncPanels();
    } else {
      final reply = await WindowController.fromWindowId(rootId)
          .invokeMethod<Map>('ready', {'kind': kind, 'id': window!.windowId});
      if (reply != null) {
        await _applyState(Map<String, dynamic>.from(reply['state'] as Map));
        await _setPosition(Offset(
            (reply['x'] as num).toDouble(), (reply['y'] as num).toDouble()));
      }
      _started = true;
      // Main serializes initial visibility with dialogs/minimize/preferences.
      await WindowController.fromWindowId(rootId)
          .invokeMethod('presentable', {'kind': kind});
      _syncRemoteKaraokeAnchor();
    }
    _notify();
  }

  bool get _linuxVisualizations =>
      Platform.isLinux &&
      (Platform.environment['DISPLAY']?.isNotEmpty ?? false) &&
      Platform.environment['GDK_BACKEND'] != 'wayland';

  Future<Directory> _androidBundledPresets(Directory support) async {
    final target =
        Directory(path.join(support.path, 'visualizations', 'bundled'));
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    const prefix = 'assets/visualizations/presets/';
    for (final asset
        in manifest.listAssets().where((name) => name.startsWith(prefix))) {
      final destination =
          File(path.join(target.path, asset.substring(prefix.length)));
      await destination.parent.create(recursive: true);
      final bytes = await rootBundle.load(asset);
      await destination.writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          flush: true);
    }
    return target;
  }

  Future<void> setMobileVisualizationVisible(bool visible) async {
    if (desktop) return;
    _mobileVisualizationVisible = visible;
    await visualizations?.suspend(!visible || _mobileDialogDepth > 0);
  }

  void setMobileVisualizationViewport(Size logicalSize, double pixelRatio) {
    final v = visualizations;
    if (desktop || v == null || logicalSize.isEmpty || !pixelRatio.isFinite) {
      return;
    }
    final size = Size(
        (logicalSize.width * pixelRatio).roundToDouble().clamp(1, 4096),
        (logicalSize.height * pixelRatio).roundToDouble().clamp(1, 4096));
    if (_mobileViewport == size &&
        (v.state['width'] == size.width.toInt() &&
                v.state['height'] == size.height.toInt() ||
            _mobileViewportTimer?.isActive == true)) {
      return;
    }
    _mobileViewport = size;
    v.width = size.width.toInt();
    v.height = size.height.toInt();
    _mobileViewportTimer?.cancel();
    _mobileViewportTimer = Timer(const Duration(milliseconds: 120), () async {
      if (_disposed || !v.opened) return;
      try {
        await v.command(3, a: v.width, b: v.height);
      } catch (error) {
        v.showError(error);
      }
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Map<String, dynamic> _sessionState() {
    final v = visualizations;
    return {
      ...owner!.toJson(),
      ...?deviceLink?.remote.view,
      'karaoke': _karaokeState(),
      'karaokeStage': _karaokeState(stage: true),
      'karaokeSource': _readKaraokeSourceAnchor(),
      'karaokeActive': owner!.karaokeActive,
      'sessionRevision': ++_sessionRevision,
      'outputDeviceId': owner!.outputDeviceId,
      'auxVisible': Map<String, bool>.from(_auxVisible),
      'auxSizes': {
        for (final k in auxiliaryKinds)
          k: [panelSize(k).width, panelSize(k).height]
      },
      'systemLogs': systemLog.entries,
      'visualizations': v == null
          ? <String, dynamic>{}
          : {
              'selected': v.selected,
              'choices': [
                for (final p in v.choices)
                  {
                    'id': p.id,
                    'title': p.title,
                    'label': v.label(p),
                    'bundled': p.bundled
                  }
              ],
              'opened': v.opened,
              'locked': v.locked,
              'random': v.random,
              'favoritesOnly': v.favoritesOnly,
              'fps': v.fps,
              'interval': v.interval,
              'favorites': v.favorites.toList(),
              'error': v.error,
              'importSummary': v.importSummary,
              'importProgress': v.importProgress,
              'importing': v.importing,
              'canCancelImport': v.canCancelImport,
              'selectedImported': v.current?.bundled == false,
              'importPackages': v.importPackages,
              'importedCount': v.importedCount,
              'gpu': v.state['gpu'],
              'fullscreen': v.state['fullscreen'] == true,
              if (!desktop) 'state': v.state,
            }
    };
  }

  void _visualizationChanged() {
    if (_disposed || _closing) return;
    final v = visualizations!;
    final signature =
        '${v.opened}/${v.selected}/${v.state['fullscreen']}/${v.error}';
    if (signature != _lastVisual) {
      _lastVisual = signature;
      systemLog.add('visualization',
          'Preset: ${v.current?.title ?? v.selected}; ${v.opened ? 'open' : 'closed'}; fullscreen: ${v.state['fullscreen'] == true}.');
      if (v.error != null) {
        systemLog.add('renderer',
            '${v.error}\nExit: ${v.state['exitCode']}; frame: ${v.state['width']}×${v.state['height']}; GPU: ${v.state['gpu']}',
            level: 'error');
      }
    }
    data = _sessionState();
    _broadcast();
    _notify();
  }

  Future<void> showAuxiliary(String panel) async {
    if (!isMain) {
      await command('showAuxiliary', {'panel': panel});
      return;
    }
    if (!auxiliaryKinds.contains(panel)) return;
    if (!desktop && panel == 'karaokeStage') {
      await setMobileKaraokeVisible(true);
      return;
    }
    if (panel == 'karaoke') {
      _karaokeSelection ??= _selectedKaraokeTrack?.path;
      _karaokeObservedPath = _selectedKaraokeTrack?.locator;
      await _refreshKaraokeSong();
    }
    if (!desktop) {
      _auxVisible[panel] = true;
      if (panel == 'karaoke') {
        _openKaraokeTools();
        _stageKaraokeManaged = true;
        unawaited(_reconcileKaraokeStage());
      }
      data = _sessionState();
      _notify();
      if (panel != 'visualization' && onShowMobileAuxiliary != null) {
        try {
          await onShowMobileAuxiliary?.call(panel);
        } finally {
          _auxVisible[panel] = false;
          if (panel == 'karaoke') await _vocals?.stop();
          if (panel == 'karaoke') await _karaokePackages?.close();
          if (panel == 'karaoke') _cancelKaraokeWork();
          if (panel == 'karaoke') await _reconcileKaraokeStage();
          data = _sessionState();
          _notify();
        }
      }
      return;
    }
    _auxVisible[panel] = true;
    if (panel == 'karaoke') _openKaraokeTools();
    if (panel == 'karaoke' || panel == 'karaokeStage') {
      _stageKaraokeManaged = true;
      unawaited(_reconcileKaraokeStage());
    }
    _raiseRequested.add(panel);
    data = _sessionState();
    _broadcast();
    _notify();
    await _syncPanels();
    await _raiseAuxiliary(panel);
  }

  Future<void> _hideAuxiliary(String panel) async {
    if (!desktop && panel == 'karaokeStage') {
      await setMobileKaraokeVisible(false);
      return;
    }
    if (panel == 'mediaLibrary') _libraryQueueIntent++;
    if (panel == 'deviceLink' && deviceLink != null) {
      deviceLink!.link.cancelConnect();
    }
    _auxVisible[panel] = false;
    if (panel == 'karaoke') await _vocals?.stop();
    if (panel == 'karaoke') await _karaokePackages?.close();
    _raiseRequested.remove(panel);
    if (panel == 'karaoke') _cancelLrclibWork();
    if ((panel == 'karaoke' || panel == 'karaokeStage') &&
        _auxVisible['karaoke'] != true &&
        _auxVisible['karaokeStage'] != true) {
      _cancelKaraokeWork();
    }
    if (panel == 'visualization') await visualizations?.close();
    if (panel == 'karaoke' || panel == 'karaokeStage') {
      _stageKaraokeManaged = true;
      await _reconcileKaraokeStage();
    }
    data = _sessionState();
    _broadcast();
    await _syncPanels();
    _notify();
  }

  Future<void> _toggleAuxiliary(String panel) async {
    if (_auxVisible[panel] == true) {
      await _hideAuxiliary(panel);
    } else if (panel == 'visualization') {
      await visualizations?.open();
    } else {
      await showAuxiliary(panel);
    }
  }

  Future<void> _raiseAuxiliary(String panel) async {
    if (!_raiseRequested.contains(panel) ||
        !_presentable.contains(panel) ||
        _closing ||
        _trayHidden ||
        _minimized ||
        _dialogDepth > 0 ||
        !panelVisible(panel)) {
      return;
    }
    _raiseRequested.remove(panel);
    await panels[panel]?.invokeMethod('focusAuxiliary');
  }

  Future<Map?> _monitorWorkArea() async {
    if (!Platform.isWindows && !Platform.isLinux) return null;
    return const MethodChannel('crossamp/lifecycle')
        .invokeMethod<Map>('workArea');
  }

  Future<void> showSystemMessage(String message) async {
    if (!desktop) {
      await onShowMessage?.call(message);
      return;
    }
    if (!isMain) {
      await command('messageDetails', {'text': message});
      return;
    }
    systemLog.add('message', message);
    await showAuxiliary('systemLogs');
  }

  Future<void> visualizationAction(String op, Map<String, dynamic> args) =>
      command('visualizationAction', {'action': op, 'values': args});
  Future<void> _visualizationAction(
      String op, Map<String, dynamic> args) async {
    final v = visualizations;
    if (v == null) return;
    switch (op) {
      case 'open':
        await v.open();
        break;
      case 'close':
        await command('hide', {'panel': 'visualization'});
        break;
      case 'fullscreen':
        if (Platform.isLinux) {
          await panels['visualization']?.invokeMethod('toggleFullscreen');
        } else {
          await v.command(2, a: -1);
        }
        break;
      case 'select':
        await v.select(args['id'] as String);
        break;
      case 'next':
        await v.next(args['previous'] == true);
        break;
      case 'random':
        await v.randomPreset();
        break;
      case 'favorite':
        await v.favorite();
        break;
      case 'removeImport':
        await v.removeImport(args['id'] as String);
        break;
      case 'removePackage':
        await v.removePackage(args['id'] as String,
            expectedCount: args['expectedCount'] as int);
        break;
      case 'removeAllImports':
        await v.removeAllImports(expectedCount: args['expectedCount'] as int);
        break;
      case 'settings':
        await v.settings(
            pin: args['pin'] as bool?,
            shuffle: args['shuffle'] as bool?,
            onlyFavorites: args['onlyFavorites'] as bool?,
            seconds: args['seconds'] as int?,
            frameRate: args['frameRate'] as int?);
        break;
      case 'cancelImport':
        v.cancelImport();
        break;
      case 'importFiles':
        if (Platform.isAndroid) {
          await v.importFiles(
              AndroidRuntime.paths(await AndroidRuntime.pick('presets')));
          break;
        }
        final result = await FilePicker.platform.pickFiles(
            type: FileType.custom,
            allowedExtensions: ['milk'],
            allowMultiple: true);
        if (result != null) {
          await v.importFiles(result.paths.whereType<String>().toList());
        }
        break;
      case 'importFolder':
        if (Platform.isAndroid) {
          final selection = await AndroidRuntime.pick('presetTree');
          if (selection != null) {
            await v.importFolder(selection['root'] as String);
          }
          break;
        }
        final dir = await FilePicker.platform.getDirectoryPath();
        if (dir != null) await v.importFolder(dir);
        break;
    }
  }

  Future<void> _prepareVisualization() async {
    if (!desktop) {
      await showAuxiliary('visualization');
      return;
    }
    await showAuxiliary('visualization');
    await waitUntilPanelReady('visualization');
    await _bindVisualization();
  }

  Future<void> waitUntilPanelReady(String panel) async {
    if (!_presentable.contains(panel)) {
      await _panelReady
          .putIfAbsent(panel, () => Completer<void>())
          .future
          .timeout(const Duration(seconds: 15));
    }
  }

  Future<void> _bindVisualization() async {
    if (!isMain || !_presentable.contains('visualization')) return;
    final info =
        await panels['visualization']!.invokeMethod<Map>('surfaceInfo');
    if (info != null) {
      await const MethodChannel('crossamp/visualizations')
          .invokeMethod('bind', info);
    }
  }

  Future<Map<String, dynamic>> _surfaceInfo() async {
    final handle = await const MethodChannel('crossamp/surface')
        .invokeMethod<int>('handle');
    final size = await windowManager.getSize();
    final ratio = ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    return {
      'handle': handle,
      'x': (12 * scale * ratio).round(),
      'y': (20 * scale * ratio).round(),
      'width': ((size.width - 32 * scale) * ratio).round(),
      'height': ((size.height - 38 * scale - 20) * ratio).round()
    };
  }

  Offset? _auxResizeOrigin, _auxResizePendingPointer;
  Size? _auxResizeInitial;
  Rect? _auxResizeBounds;
  List<Rect> _auxResizeTargets = const [];
  int _auxResizeTicket = 0, _auxGeometryDepth = 0;
  Future<void>? _auxResizeStarting, _auxResizeApplying, _auxResizeEnding;
  Future<void> _auxGeometryWrites = Future<void>.value();
  bool get _canResizeAuxiliary =>
      desktop &&
      auxiliary &&
      !_disposed &&
      !_closing &&
      !_minimized &&
      _dialogDepth == 0 &&
      _auxGeometryDepth == 0;
  bool _currentAuxiliaryResize(int ticket) =>
      _canResizeAuxiliary &&
      ticket == _auxResizeTicket &&
      _auxResizeOrigin != null;

  void _cancelAuxiliaryResize() {
    _auxResizeTicket++;
    _auxResizeOrigin = null;
    _auxResizeInitial = null;
    _auxResizePendingPointer = null;
    _resizeTimer?.cancel();
  }

  Future<void> beginAuxiliaryResize(Offset pointer) async {
    if (!_canResizeAuxiliary || !pointer.dx.isFinite || !pointer.dy.isFinite) {
      return;
    }
    final ticket = ++_auxResizeTicket;
    final previousApply = _auxResizeApplying;
    _resizeTimer?.cancel();
    _auxResizeOrigin = pointer;
    _auxResizeInitial = null;
    _auxResizePendingPointer = null;
    _auxResizeEnding = null;
    final starting = _resizeAuxiliarySafely(() async {
      await previousApply;
      if (!_currentAuxiliaryResize(ticket)) return;
      final initial = await windowManager.getBounds();
      if (!_currentAuxiliaryResize(ticket)) return;
      final targets = await resizeTargets();
      if (!_currentAuxiliaryResize(ticket)) return;
      _auxResizeInitial = initial.size;
      _auxResizeBounds = initial;
      _auxResizeTargets = targets;
      await _applyAuxiliaryResize();
    }());
    _auxResizeStarting = starting;
    await starting;
    if (identical(_auxResizeStarting, starting)) _auxResizeStarting = null;
  }

  Future<void> updateAuxiliaryResize(Offset pointer) async {
    if (!_currentAuxiliaryResize(_auxResizeTicket) ||
        !pointer.dx.isFinite ||
        !pointer.dy.isFinite) {
      return;
    }
    _auxResizePendingPointer = pointer;
    await _resizeAuxiliarySafely(_applyAuxiliaryResize());
  }

  Future<void> endAuxiliaryResize() {
    final ending = _auxResizeEnding;
    if (ending != null) return ending;
    final task = _resizeAuxiliarySafely(() async {
      final ticket = _auxResizeTicket;
      await _auxResizeStarting;
      if (!_currentAuxiliaryResize(ticket)) return;
      await _applyAuxiliaryResize();
      if (!_currentAuxiliaryResize(ticket)) return;
      final size = await windowManager.getSize();
      if (!_currentAuxiliaryResize(ticket)) return;
      _auxResizeOrigin = null;
      _auxResizeInitial = null;
      _auxResizePendingPointer = null;
      _resizeTimer?.cancel();
      await _commitAuxiliarySize(size);
    }());
    late final Future<void> completed;
    completed = task.whenComplete(() {
      if (identical(_auxResizeEnding, completed)) _auxResizeEnding = null;
    });
    _auxResizeEnding = completed;
    return completed;
  }

  Future<void> _applyAuxiliaryResize() {
    if (_auxResizeInitial == null) return Future<void>.value();
    final applying = _auxResizeApplying;
    if (applying != null) return applying;
    final ticket = _auxResizeTicket;
    final task = () async {
      while (_currentAuxiliaryResize(ticket) &&
          _auxResizeInitial != null &&
          _auxResizePendingPointer != null) {
        final delta = _auxResizePendingPointer! - _auxResizeOrigin!;
        _auxResizePendingPointer = null;
        final initial = _auxResizeInitial!;
        await windowManager.setSize(snapResizeTarget(
            _auxResizeBounds!,
            Size(initial.width + delta.dx, initial.height + delta.dy),
            _auxResizeTargets,
            minimum: minimumAuxiliarySize(kind),
            maximum: const Size(4096, 4096)));
      }
    }();
    late final Future<void> completed;
    completed = task.whenComplete(() {
      if (identical(_auxResizeApplying, completed)) _auxResizeApplying = null;
    });
    _auxResizeApplying = completed;
    return completed;
  }

  Future<void> _resizeAuxiliarySafely(Future<void> action) async {
    final ticket = _auxResizeTicket;
    try {
      await action;
    } catch (error) {
      if (_disposed || _closing || ticket != _auxResizeTicket) return;
      _cancelAuxiliaryResize();
      try {
        await command(
            'reportError', {'message': 'Could not resize $kind: $error'});
      } catch (_) {
        // The main engine may already be shutting down.
      }
    }
  }

  Future<void> _persistAuxiliarySize() async {
    if (!_started || !_canResizeAuxiliary || _auxResizeOrigin != null) return;
    if (Platform.isLinux && await windowManager.isFullScreen()) return;
    final ticket = _auxResizeTicket;
    await _resizeAuxiliarySafely(() async {
      final size = await windowManager.getSize();
      if (!_canResizeAuxiliary ||
          _auxResizeOrigin != null ||
          ticket != _auxResizeTicket) {
        return;
      }
      await _commitAuxiliarySize(size);
    }());
  }

  Future<void> _commitAuxiliarySize(Size size) async {
    await command('auxiliarySize',
        {'panel': kind, 'width': size.width, 'height': size.height});
    await _reportMoved(snap: false);
  }

  Future<void> _reportVisualizationSurfaceChanged() async {
    try {
      await _auxGeometryWrites;
      if (_disposed || _closing || kind != 'visualization' || !desktop) return;
      await WindowController.fromWindowId(rootId)
          .invokeMethod('visualizationSurfaceChanged');
    } catch (_) {
      // Startup/shutdown may remove either engine before this notification.
    }
  }

  void _ownerChanged() {
    if (_disposed) return;
    final player = owner!;
    final lyricPath = _selectedKaraokeTrack?.locator;
    if (_auxVisible['karaoke'] == true && lyricPath != _karaokeObservedPath) {
      _karaokeObservedPath = lyricPath;
      unawaited(_refreshKaraokeSong());
    }
    if (_stageKaraokeManaged) {
      unawaited(_reconcileKaraokeStage());
    }
    final selected =
        player.currentIndex >= 0 && player.currentIndex < player.tracks.length
            ? player.tracks[player.currentIndex]
            : null;
    if (selected?.source.isLive == true &&
        player.playback.status == 'playing' &&
        player.playback.error == null &&
        selected!.path != _lastRadioHistoryPath) {
      final library = radioLibrary;
      if (library != null) {
        _lastRadioHistoryPath = selected.path;
        final known = [
          ...library.favorites,
          ...library.manualStations,
          ...library.history
        ];
        final station = _radioStations[selected.source.wire] ??
            known
                .where((station) => station.url == selected.locator)
                .firstOrNull ??
            RadioStation.manual(name: selected.title, url: selected.locator);
        unawaited(library.recordPlayed(station));
      }
    } else if (player.playback.status == 'stopped' &&
        player.playback.error == null) {
      _lastRadioHistoryPath = null;
    }
    if (Platform.isAndroid) {
      unawaited(AndroidRuntime.update(owner!.playback,
              canSeek: selected?.source.isLive != true &&
                  player.playback.durationMs > 0,
              canNext: player.tracks.length > 1,
              canPrevious: player.tracks.isNotEmpty,
              artist: selected?.artist ?? '',
              album: selected?.album ?? '')
          .catchError((Object error) {
        systemLog.add('android', '$error', level: 'error');
      }));
    }
    final signature = '${owner!.playback.status}/${owner!.currentIndex}';
    if (signature != _lastPlayback) {
      _lastPlayback = signature;
      systemLog.add('audio', '$signature · ${owner!.playback.title}');
    }
    final message = owner!.latestError;
    if (message != null && message != _loggedPlayerError) {
      _loggedPlayerError = message;
      systemLog.add('player', message, level: 'error');
    }
    final transition = owner!.latestTransitionNotice;
    if (transition != null && transition != _loggedTransition) {
      _loggedTransition = transition;
      systemLog.add('transition', transition);
    }
    final eq = '${owner!.eqEnabled}/${owner!.preamp}/${owner!.bands}';
    if (eq != _loggedEq) {
      _loggedEq = eq;
      systemLog.add('eq',
          'EQ ${owner!.eqEnabled ? 'ON' : 'OFF'}; preamp: ${owner!.preamp} dB; bands: ${owner!.bands} dB');
    }
    final balance = '${owner!.playback.balance}';
    if (balance != _loggedBalance) {
      _loggedBalance = balance;
      systemLog.add('audio', 'Balance: $balance');
    }
    data = _sessionState();
    unawaited(_applyState(data));
    if (_started) {
      unawaited(_syncPanels());
      _broadcast();
    }
    _notify();
  }

  Future<void> _applyState(Map<String, dynamic> state) async {
    final revision = (state['stateRevision'] as num?)?.toInt();
    final sessionRevision = (state['sessionRevision'] as num?)?.toInt();
    if ((revision != null && revision < _stateRevision) ||
        (sessionRevision != null &&
            sessionRevision < _appliedSessionRevision)) {
      return;
    }
    if (revision != null) _stateRevision = revision;
    if (sessionRevision != null) _appliedSessionRevision = sessionRevision;
    data = state;
    if (!isMain) {
      _auxVisible.clear();
      _auxVisible
          .addAll(Map<String, bool>.from(state['auxVisible'] as Map? ?? {}));
      for (final entry in (state['auxSizes'] as Map? ?? {}).entries) {
        final size = entry.value as List;
        _auxSizes[entry.key as String] =
            Size((size[0] as num).toDouble(), (size[1] as num).toDouble());
      }
      _syncRemoteKaraokeAnchor();
    }
    final playlistSize = Size(playlistWidth, playlistHeight);
    if (desktop &&
        (_appliedScale != scale ||
            (kind == 'playlist' && _appliedPlaylistSize != playlistSize))) {
      _appliedScale = scale;
      _appliedPlaylistSize = playlistSize;
      if (_dialogDepth == 0) {
        await resize();
        if (kind == 'visualization') {
          // Notify only after this engine has applied its new scale and bounds.
          unawaited(_reportVisualizationSurfaceChanged());
        }
      }
    }
    // A newer broadcast may arrive while native resizing is pending.
    if (_disposed || !identical(data, state)) return;
    final path = state['skinPath'] as String?;
    if (path != _loadedPath && path != _requestedPath && path != _failedPath) {
      await loadSkin(path, commit: false);
    }
    _notify();
  }

  Future<void> loadSkin(String? path, {bool commit = true}) async {
    final ticket = ++_skinTicket;
    _requestedPath = path;
    _failedPath = null;
    loadingSkin = true;
    skinError = null;
    _notify();
    try {
      if (path == null) {
        SkinService.instance.clear();
        skin = null;
      } else {
        final loaded = await SkinService.instance.loadFromFile(path);
        if (ticket != _skinTicket) return;
        skin = loaded;
      }
      _loadedPath = path;
      if (commit && isMain) owner!.setSkin(path);
    } catch (e) {
      if (ticket == _skinTicket) {
        _failedPath = path;
        skinError = 'Could not load skin: $e';
        if (commit) owner?.reportError(skinError!);
      }
    } finally {
      if (ticket == _skinTicket) {
        loadingSkin = false;
        _requestedPath = null;
        _notify();
      }
    }
  }

  Future<void> resize() => _replacePlaylistGeometry(_resizeWindow);

  Future<void> _resizeWindow() async {
    if (!desktop || _disposed || _closing) return;
    if (auxiliary) {
      await windowManager.setMinimumSize(minimumAuxiliarySize(kind));
      await windowManager.setMaximumSize(const Size(4096, 4096));
      await windowManager.setSize(logicalSize);
      await windowManager.setResizable(true);
      return;
    }
    final size = logicalSize * scale;
    final canResizeVertically = kind == 'playlist' && !shaded;
    final minimum = Size(
        (canResizeVertically ? classicPanelWidth : logicalSize.width) * scale,
        (canResizeVertically ? classicPanelHeight : logicalSize.height) *
            scale);
    final maximum = Size(
        (canResizeVertically ? maximumPlaylistWidth : logicalSize.width) *
            scale,
        (canResizeVertically ? maximumPlaylistHeight : logicalSize.height) *
            scale);
    // Release the previous fixed bounds first; otherwise switching from 2x to
    // 1x can leave the old minimum larger than the new maximum.
    // GTK pins a non-resizable window to its initial size (1280x720 for a
    // secondary engine). Use matching min/max bounds for fixed panels instead.
    if (!Platform.isLinux) await windowManager.setResizable(false);
    await windowManager.setMinimumSize(const Size(1, 1));
    await windowManager.setMaximumSize(
        const Size(maximumPlaylistHeight * 2, maximumPlaylistHeight * 2));
    await windowManager.setSize(size);
    await windowManager.setMinimumSize(minimum);
    await windowManager.setMaximumSize(maximum);
    if (!Platform.isLinux) {
      await windowManager.setResizable(canResizeVertically);
    }
    if (isMain) frames['main'] = await windowManager.getBounds();
  }

  /// Native classic windows are tiny. Give message details a readable surface,
  /// then restore the user's panel geometry without persisting dialog dimensions.
  Future<T> withReadableDialog<T>(Future<T> Function() show) async {
    if (!desktop) {
      _mobileDialogDepth++;
      await visualizations?.suspend(true);
      try {
        return await show();
      } finally {
        _mobileDialogDepth--;
        await visualizations
            ?.suspend(!_mobileVisualizationVisible || _mobileDialogDepth > 0);
      }
    }
    if (_dialogDepth > 0) return show();
    return _replacePlaylistGeometry(() => _showReadableDialog(show));
  }

  Future<T> _showReadableDialog<T>(Future<T> Function() show) async {
    _resizeTimer?.cancel();
    final bounds = await windowManager.getBounds();
    _dialogDepth++;
    await visualizations?.suspend(true);
    try {
      if (isMain) {
        for (final entry in panels.entries.toList()) {
          await entry.value.hide();
          _visibility[entry.key] = false;
        }
      }
      if (!Platform.isLinux) await windowManager.setResizable(false);
      await windowManager.setMinimumSize(const Size(1, 1));
      await windowManager.setMaximumSize(const Size(8192, 8192));
      await windowManager.setSize(const Size(560, 360));
      await windowManager.center();
      return await show();
    } finally {
      _ignoreMovesUntil = DateTime.now().add(const Duration(milliseconds: 300));
      await windowManager.setBounds(bounds);
      _dialogDepth--;
      if (!_disposed && !_closing) await _resizeWindow();
      if (isMain && !_disposed && !_closing && !_trayHidden) {
        await _syncPanels();
        await windowManager.focus();
      }
    }
  }

  Future<T> _replacePlaylistGeometry<T>(Future<T> Function() action) {
    if (desktop && auxiliary) {
      _auxGeometryDepth++;
      final starting = _auxResizeStarting, applying = _auxResizeApplying;
      _cancelAuxiliaryResize();
      final task = _auxGeometryWrites.then<T>((_) async {
        await Future.wait<void>([
          for (final pending in [starting, applying])
            if (pending != null) pending.catchError((Object _) {}),
        ]);
        return action();
      });
      final completed = task.whenComplete(() => _auxGeometryDepth--);
      _auxGeometryWrites =
          completed.then<void>((_) {}, onError: (Object _, StackTrace __) {});
      return completed;
    }
    if (!desktop || kind != 'playlist') return action();
    _playlistGeometryDepth++;
    _resizeTimer?.cancel();
    final starting = _playlistResizeStarting;
    final applying = _playlistResizeApplying;
    // Replacement cancels the uncommitted drag. Never read replacement geometry
    // (a 14px shade or a dialog) back as the expanded playlist preference.
    _playlistResizeTicket++;
    _playlistResizeOrigin = null;
    _playlistResizeInitialSize = null;
    _playlistResizePendingPointer = null;
    final task = _playlistGeometryWrites.then<T>((_) async {
      await Future.wait<void>([
        for (final pending in [starting, applying])
          if (pending != null)
            pending.catchError((Object _) {
              // Failure of a canceled drag must not block replacement geometry.
            }),
      ]);
      return action();
    });
    final completed = task.whenComplete(() => _playlistGeometryDepth--);
    _playlistGeometryWrites =
        completed.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return completed;
  }

  Future<void> beginPlaylistResize(Offset pointer) async {
    if (!desktop ||
        kind != 'playlist' ||
        shaded ||
        _closing ||
        _disposed ||
        _dialogDepth > 0 ||
        _playlistGeometryDepth > 0 ||
        !pointer.dx.isFinite ||
        !pointer.dy.isFinite) {
      return;
    }
    final ticket = ++_playlistResizeTicket;
    final previousApply = _playlistResizeApplying;
    _resizeTimer?.cancel();
    _playlistResizeOrigin = pointer;
    _playlistResizePendingPointer = null;
    _playlistResizeInitialSize = null;
    _playlistResizeScale = scale;
    _playlistResizeEnding = null;
    final starting = _resizePlaylistSafely(() async {
      // Finish any previous native write before reading the next drag's origin.
      try {
        await previousApply;
      } catch (_) {
        // A failed previous gesture must not cancel this new gesture.
      }
      if (_disposed || ticket != _playlistResizeTicket) return;
      final initial = await windowManager.getBounds();
      if (_disposed || ticket != _playlistResizeTicket) return;
      final targets = await resizeTargets();
      if (_disposed || ticket != _playlistResizeTicket) return;
      _playlistResizeInitialSize = initial.size;
      _playlistResizeBounds = initial;
      _playlistResizeTargets = targets;
      await _applyPlaylistResize();
    }());
    _playlistResizeStarting = starting;
    await starting;
    if (identical(_playlistResizeStarting, starting)) {
      _playlistResizeStarting = null;
    }
  }

  Future<void> updatePlaylistResize(Offset pointer) async {
    if (_playlistResizeOrigin == null ||
        !pointer.dx.isFinite ||
        !pointer.dy.isFinite) {
      return;
    }
    _playlistResizePendingPointer = pointer;
    await _resizePlaylistSafely(_applyPlaylistResize());
  }

  Future<void> endPlaylistResize() {
    final ending = _playlistResizeEnding;
    if (ending != null) return ending;
    final task = _endPlaylistResize();
    late final Future<void> completed;
    completed = task.whenComplete(() {
      if (identical(_playlistResizeEnding, completed)) {
        _playlistResizeEnding = null;
      }
    });
    _playlistResizeEnding = completed;
    return completed;
  }

  Future<void> _endPlaylistResize() async {
    final ticket = _playlistResizeTicket;
    await _resizePlaylistSafely(() async {
      await _playlistResizeStarting;
      if (_disposed || ticket != _playlistResizeTicket) return;
      await _applyPlaylistResize();
      if (_disposed ||
          ticket != _playlistResizeTicket ||
          _playlistResizeOrigin == null) {
        return;
      }
      final size = await windowManager.getSize();
      if (_disposed ||
          ticket != _playlistResizeTicket ||
          _playlistResizeOrigin == null) {
        return;
      }
      final logical = size / _playlistResizeScale;
      _playlistResizeOrigin = null;
      _playlistResizeInitialSize = null;
      _playlistResizePendingPointer = null;
      _resizeTimer?.cancel();
      await command(
          'playlistSize', {'width': logical.width, 'height': logical.height});
      await _reportMoved(snap: false);
    }());
  }

  Future<void> _applyPlaylistResize() {
    if (_playlistResizeInitialSize == null) return Future<void>.value();
    final applying = _playlistResizeApplying;
    if (applying != null) return applying;
    final task = () async {
      while (!_disposed &&
          _playlistResizeOrigin != null &&
          _playlistResizeInitialSize != null &&
          _playlistResizePendingPointer != null) {
        final pointer = _playlistResizePendingPointer!;
        _playlistResizePendingPointer = null;
        final requested = playlistResizeTarget(_playlistResizeInitialSize!,
            _playlistResizeOrigin!, pointer, _playlistResizeScale);
        final size = snapResizeTarget(
            _playlistResizeBounds!, requested, _playlistResizeTargets,
            minimum: const Size(classicPanelWidth, classicPanelHeight) *
                _playlistResizeScale,
            maximum: const Size(maximumPlaylistWidth, maximumPlaylistHeight) *
                _playlistResizeScale);
        // One native write in flight; new movement replaces the pending position.
        await windowManager.setSize(size);
      }
    }();
    final completed = task.whenComplete(() => _playlistResizeApplying = null);
    _playlistResizeApplying = completed;
    return completed;
  }

  Future<void> _resizePlaylistSafely(Future<void> action) async {
    final ticket = _playlistResizeTicket;
    try {
      await action;
    } catch (error) {
      if (ticket != _playlistResizeTicket || _playlistResizeOrigin == null) {
        return;
      }
      _playlistResizeOrigin = null;
      _playlistResizeInitialSize = null;
      _playlistResizePendingPointer = null;
      if (!_disposed && !_closing) {
        try {
          await command(
              'reportError', {'message': 'Could not resize playlist: $error'});
        } catch (_) {
          // The main engine may already be closing.
        }
      }
    }
  }

  Future<void> toggleShade() => _replacePlaylistGeometry(() async {
        shaded = !shaded;
        if (desktop && kind == 'playlist') {
          await _resizeWindow();
        } else {
          await resize();
        }
        _notify();
        if (desktop) await _reportMoved(snap: false);
      });

  Future<void> drag() async {
    if (desktop) await windowManager.startDragging();
  }

  Future<void> _setPosition(Offset position) async {
    _ignoreMovesUntil = DateTime.now().add(const Duration(milliseconds: 200));
    await windowManager.setPosition(position);
  }

  Future<void> _syncPanels() async {
    if (!desktop ||
        !isMain ||
        !_started ||
        _closing ||
        _trayHidden ||
        _minimized ||
        _dialogDepth > 0) {
      return;
    }
    await visualizations?.suspend(false);
    for (final panel in ['equalizer', 'playlist', ...auxiliaryKinds]) {
      // Creating/showing another engine yields. A dialog or minimize may have
      // started since this synchronization pass entered.
      if (_closing || _trayHidden || _minimized || _dialogDepth > 0) return;
      final visible = panelVisible(panel);
      final existing = panels[panel];
      if (existing != null &&
          _presentable.contains(panel) &&
          _visibility[panel] != visible) {
        _visibility[panel] = visible;
        if (visible) {
          await existing.show();
          if (_closing || _trayHidden || _minimized || _dialogDepth > 0) {
            await existing.hide();
            _visibility[panel] = false;
          }
        } else {
          await existing.hide();
        }
      } else if (existing == null && visible && _creating.add(panel)) {
        try {
          final child = await WindowController.create(WindowConfiguration(
              hiddenAtLaunch: true,
              arguments:
                  jsonEncode({'kind': panel, 'rootId': window!.windowId})));
          panels.putIfAbsent(panel, () => child);
          _visibility.putIfAbsent(panel, () => false);
        } catch (e) {
          owner!.reportError('Could not open $panel: $e');
        } finally {
          _creating.remove(panel);
        }
      }
    }
  }

  void _broadcast() {
    for (final entry in panels.entries) {
      if (!_ready.contains(entry.key)) continue;
      final state = Map<String, dynamic>.from(data);
      if (entry.key != 'karaoke') state.remove('karaoke');
      // The settings window also contains the live stage, independent of its
      // preparation selection. Both snapshots must cross that engine boundary.
      if (entry.key != 'karaokeStage' && entry.key != 'karaoke') {
        state.remove('karaokeStage');
      }
      unawaited(entry.value.invokeMethod('state', state).catchError((Object e) {
        // An auxiliary engine may be closing; the main player remains usable.
        _ready.remove(entry.key);
        _presentable.remove(entry.key);
        return null;
      }));
    }
  }

  void _karaokeAnchorChanged() {
    if (_disposed || _closing) return;
    // Windows displays independently measure their owner IPC request/receipt
    // interval. Android shares this isolate and needs no transport mapping.
    if (!desktop) _applyKaraokeAnchor(owner!.sourceTimeline.toJson());
  }

  Map<String, dynamic> _readKaraokeSourceAnchor({String? panel}) {
    final player = owner!;
    final usable = !_disposed &&
        !_closing &&
        player.karaokeActive &&
        (panel == null ||
            (_auxVisible[panel] == true &&
                !_trayHidden &&
                !_minimized &&
                _dialogDepth == 0));
    return {
      'path': player.playback.path,
      'active': player.karaokeActive,
      'timeline': {
        ...player.sourceTimeline.toJson(),
        'status': player.playback.status,
        if (!usable) 'valid': false,
        if (!usable) 'advancing': false,
      },
    };
  }

  void _syncRemoteKaraokeAnchor() {
    if (!_usesRemoteKaraokeAnchor || _disposed) return;
    final remote = _remoteKaraokeAnchor ??= RemoteKaraokeAnchor(
      request: () async {
        final value = await WindowController.fromWindowId(rootId)
            .invokeMethod<Map>('readKaraokeAnchor', {'kind': kind});
        if (value == null) throw StateError('The audio owner is unavailable.');
        return Map<String, dynamic>.from(value);
      },
      onChanged: (anchor) => _applyRemoteKaraokeAnchor(anchor),
    );
    final state = Map<String, dynamic>.from(data['karaokeStage'] as Map? ?? {});
    final track = state['track'] as Map?;
    remote.updateState(
        Map<String, dynamic>.from(data['karaokeSource'] as Map? ?? {}),
        track?['id'] as String?);
    remote.setEnabled(_started &&
        !_closing &&
        !_minimized &&
        data['karaokeActive'] == true &&
        _auxVisible[kind] == true);
    _applyRemoteKaraokeAnchor(remote.clock.toJson(), notify: false);
  }

  void _applyRemoteKaraokeAnchor(Map<String, dynamic> anchor,
      {bool notify = true}) {
    if (_disposed) return;
    final state = Map<String, dynamic>.from(data['karaokeStage'] as Map? ?? {});
    state['timeline'] = anchor;
    data['karaokeStage'] = state;
    if (notify) _notify();
  }

  void _applyKaraokeAnchor(Map<String, dynamic> anchor) {
    for (final key in ['karaoke', 'karaokeStage']) {
      final state = Map<String, dynamic>.from(data[key] as Map? ?? {});
      final track = state['track'] as Map?;
      state['timeline'] = {
        ...anchor,
        if (track?['id'] != playback.path) 'valid': false
      };
      data[key] = state;
    }
    _notify();
  }

  Future<dynamic> _handleMethod(MethodCall call) async {
    final args = Map<String, dynamic>.from(call.arguments as Map? ?? {});
    switch (call.method) {
      case 'testFeatureRequest':
        if (!const bool.fromEnvironment('CROSSAMP_TEST') || isMain) {
          throw MissingPluginException(call.method);
        }
        return featureRequest(kind, args['operation'] as String,
            Map<String, dynamic>.from(args['arguments'] as Map? ?? {}));
      case 'featureRequest':
        final panel = args['kind'] as String?;
        final feature = args['feature'] as String?;
        if (!isMain ||
            panel == null ||
            feature != panel ||
            panels[panel]?.windowId != args['id'] ||
            !panelVisible(panel) ||
            !_ready.contains(panel)) {
          throw StateError('This feature component is no longer active.');
        }
        return featureRequest(feature!, args['operation'] as String,
            Map<String, dynamic>.from(args['arguments'] as Map? ?? {}));
      case 'lyricStamp':
        return lyricStamp(args['trackId'] as String);
      case 'saveLyricDraft':
        await saveLyricDraft(args['trackId'] as String, args['text'] as String,
            recordingId: args['recordingId'] as String?,
            assetId: args['assetId'] as String?);
        return null;
      case 'lrclibSearch':
        return searchKaraokeLyrics(
            args['trackId'] as String, args['query'] as String);
      case 'lrclibPreview':
        return previewKaraokeLyrics(
            args['trackId'] as String, (args['id'] as num).toInt());
      case 'lrclibSave':
        await saveKaraokeLyrics(args['trackId'] as String,
            (args['id'] as num).toInt(), (args['ticket'] as num).toInt(),
            plain: args['plain'] == true);
        return true;
      case 'lrclibCancel':
        await cancelKaraokeLyricsSearch(args['trackId'] as String);
        return true;
      case 'karaokeDisplays':
        return karaokeDisplays();
      case 'karaokeFullscreen':
        if (!isMain) throw MissingPluginException();
        return const MethodChannel('crossamp/lifecycle')
            .invokeMethod<Map>('karaokeFullscreen', args);
      case 'testKaraokeFullscreen':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException();
        }
        await onKaraokeTestFullscreen?.call();
        return _karaokeFullscreenProof;
      case 'moveKaraokeStage':
        await moveKaraokeStage(args['id'] as String);
        return true;
      case 'karaokePresented':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException();
        }
        await recordKaraokePresentation(args);
        return true;
      case 'readKaraokeAnchor':
        if (!isMain ||
            !const {'karaoke', 'karaokeStage'}.contains(args['kind'])) {
          throw MissingPluginException(call.method);
        }
        // Already projected from the owner's one shared native polling lane;
        // each extra display adds IPC only, never a backend snapshot request.
        return _readKaraokeSourceAnchor(panel: args['kind'] as String);
      case 'visualizationSurfaceChanged':
        await _bindVisualization();
        return true;
      case 'testAuxiliaryBounds':
        if (!const bool.fromEnvironment('CROSSAMP_TEST') || !auxiliary) {
          throw MissingPluginException();
        }
        if (args['x'] != null) {
          await windowManager.setPosition(Offset(
              (args['x'] as num).toDouble(), (args['y'] as num).toDouble()));
        }
        await windowManager.setSize(Size((args['width'] as num).toDouble(),
            (args['height'] as num).toDouble()));
        await _persistAuxiliarySize();
        await WidgetsBinding.instance.endOfFrame;
        return true;
      case 'surfaceInfo':
        return _surfaceInfo();
      case 'toggleFullscreen':
        if (kind != 'visualization' || !Platform.isLinux) {
          throw MissingPluginException();
        }
        await windowManager.setFullScreen(!await windowManager.isFullScreen());
        return true;
      case 'focusAuxiliary':
        if (!auxiliary) throw MissingPluginException();
        if (!_closing && !_minimized && _dialogDepth == 0) {
          await windowManager.show();
          await windowManager.focus();
        }
        return true;
      case 'capture':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException(call.method);
        }
        return capture();
      case 'testNoticeState':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException(call.method);
        }
        return {
          'visible': data['visibleTransitionNotice'],
          'latest': data['latestTransitionNotice']
        };
      case 'testTapNotice':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException(call.method);
        }
        await WidgetsBinding.instance.endOfFrame;
        if (data['visibleTransitionNotice'] == null) {
          throw StateError('No visible transition notice to click');
        }
        final noticeBox =
            captureKey.currentContext!.findRenderObject()! as RenderBox;
        final point =
            noticeBox.localToGlobal(Offset(40, noticeBox.size.height - 7));
        GestureBinding.instance.handlePointerEvent(PointerDownEvent(
            pointer: 8973,
            kind: ui.PointerDeviceKind.mouse,
            position: point,
            buttons: kPrimaryMouseButton));
        GestureBinding.instance.handlePointerEvent(PointerUpEvent(
            pointer: 8973, kind: ui.PointerDeviceKind.mouse, position: point));
        await Future<void>.delayed(const Duration(milliseconds: 350));
        return data['visibleTransitionNotice'] == null;
      case 'testResizeGesture':
        if (!const bool.fromEnvironment('CROSSAMP_TEST') ||
            (kind != 'playlist' && !auxiliary)) {
          throw MissingPluginException(call.method);
        }
        // AOT regression: route mouse events through the rendered resize grip,
        // rather than calling the resize controller or setting size directly.
        await WidgetsBinding.instance.endOfFrame;
        final box = captureKey.currentContext!.findRenderObject()! as RenderBox;
        final start = box.localToGlobal(
            Offset(box.size.width - 4 * scale, box.size.height - 4 * scale));
        final delta = Offset(
            (args['dx'] as num).toDouble(), (args['dy'] as num).toDouble());
        const pointer = 8972;
        GestureBinding.instance.handlePointerEvent(PointerDownEvent(
            pointer: pointer,
            kind: ui.PointerDeviceKind.mouse,
            position: start,
            buttons: kPrimaryMouseButton));
        try {
          if ((auxiliary ? _auxResizeOrigin : _playlistResizeOrigin) == null) {
            throw StateError(
                'Rendered playlist resize grip did not receive down');
          }
          await (auxiliary ? _auxResizeStarting : _playlistResizeStarting);
          GestureBinding.instance.handlePointerEvent(PointerMoveEvent(
              pointer: pointer,
              kind: ui.PointerDeviceKind.mouse,
              position: start + delta,
              delta: delta,
              buttons: kPrimaryMouseButton));
          await (auxiliary ? _auxResizeApplying : _playlistResizeApplying);
          await WidgetsBinding.instance.endOfFrame;
          GestureBinding.instance.handlePointerEvent(PointerUpEvent(
              pointer: pointer,
              kind: ui.PointerDeviceKind.mouse,
              position: start + delta));
          await (auxiliary ? _auxResizeEnding : _playlistResizeEnding);
        } finally {
          GestureBinding.instance.handlePointerEvent(PointerCancelEvent(
              pointer: pointer,
              kind: ui.PointerDeviceKind.mouse,
              position: start + delta));
        }
        final resized = await windowManager.getSize();
        return {'width': resized.width, 'height': resized.height};
      case 'vocalState':
        if (kind == 'karaoke') {
          data = {
            ...data,
            'karaoke': {...karaokeSnapshot, 'vocal': args}
          };
          _notify();
        }
        return true;
      case 'state':
        await _applyState(args);
        return true;
      case 'ready':
        final panel = args['kind'] as String;
        panels[panel] = WindowController.fromWindowId(args['id'] as String);
        _ready.add(panel);
        _visibility.putIfAbsent(panel, () => false);
        final main = frames['main'] ?? await windowManager.getBounds();
        final top = panel == 'equalizer'
            ? main.bottom
            : main.bottom + (flag('eqVisible') ? 116 * scale : 0);
        frames[panel] = Rect.fromLTWH(
            main.left,
            top,
            auxiliaryKinds.contains(panel)
                ? panelSize(panel).width
                : (panel == 'playlist' ? playlistWidth : classicPanelWidth) *
                    scale,
            auxiliaryKinds.contains(panel)
                ? panelSize(panel).height
                : (panel == 'playlist' ? playlistHeight : classicPanelHeight) *
                    scale);
        if (auxiliaryKinds.contains(panel)) {
          final area = await _monitorWorkArea();
          if (area != null) {
            final work = _rect(Map<String, dynamic>.from(area));
            final bounds = initialAuxiliaryBounds(main, panelSize(panel), work,
                cascade: auxiliaryKinds.indexOf(panel),
                minimum: minimumAuxiliarySize(panel));
            _auxSizes[panel] = bounds.size;
            frames[panel] = bounds;
          }
        }
        return {
          'state': _sessionState(),
          'x': frames[panel]!.left,
          'y': frames[panel]!.top
        };
      case 'presentable':
        final panel = args['kind'] as String;
        _presentable.add(panel);
        if (_closing || _trayHidden || _minimized || _dialogDepth > 0) {
          await panels[panel]?.hide();
          _visibility[panel] = false;
        }
        await _syncPanels();
        await _raiseAuxiliary(panel);
        _panelReady.remove(panel)?.complete();
        return true;
      case 'command':
        await command(args['op'] as String,
            Map<String, dynamic>.from(args['args'] as Map? ?? {}));
        return true;
      case 'position':
        await _setPosition(Offset(
            (args['x'] as num).toDouble(), (args['y'] as num).toDouble()));
        return true;
      case 'bounds':
        final bounds = await windowManager.getBounds();
        return {
          'x': bounds.left,
          'y': bounds.top,
          'w': bounds.width,
          'h': bounds.height,
          'shaded': shaded,
          'skinPath': _loadedPath,
          'skinError': skinError,
          'visible': await windowManager.isVisible()
        };
      case 'resizeTargets':
        if (!isMain) throw StateError('Resize targets belong to main');
        return (await _readResizeTargets(args['kind'] as String))
            .map((r) => {'x': r.left, 'y': r.top, 'w': r.width, 'h': r.height})
            .toList();
      case 'moved':
        await _acceptMoved(args['kind'] as String, _rect(args),
            snap: args['snap'] == true);
        return true;
      case 'shade':
        await toggleShade();
        return true;
      case 'message':
        await onShowMessage?.call(args['text'] as String);
        return true;
      case 'shutdown':
        await windowManager.destroy();
        return true;
      default:
        throw MissingPluginException(call.method);
    }
  }

  Rect _rect(Map<String, dynamic> args) => Rect.fromLTWH(
      (args['x'] as num).toDouble(),
      (args['y'] as num).toDouble(),
      (args['w'] as num).toDouble(),
      (args['h'] as num).toDouble());
  Future<void> _reportMoved({required bool snap}) async {
    if (!desktop ||
        !_started ||
        _dialogDepth > 0 ||
        DateTime.now().isBefore(_ignoreMovesUntil)) {
      return;
    }
    final bounds = await windowManager.getBounds();
    if (isMain) {
      await _acceptMoved(kind, bounds, snap: snap);
    } else {
      await WindowController.fromWindowId(rootId).invokeMethod('moved', {
        'kind': kind,
        'x': bounds.left,
        'y': bounds.top,
        'w': bounds.width,
        'h': bounds.height,
        'snap': snap
      });
    }
  }

  Future<void> _acceptMoved(String panel, Rect bounds,
      {required bool snap}) async {
    if (_movingGroup) return;
    final old = frames[panel];
    final active = <String, Rect>{
      for (final e in frames.entries)
        if (panelVisible(e.key)) e.key: e.value
    };
    if (panel == 'main' && old != null) {
      final delta = bounds.topLeft - old.topLeft;
      if (delta.distance > 0) {
        _movingGroup = true;
        try {
          for (final key
              in connectedPanels(active, 'main').where((k) => k != 'main')) {
            final next = frames[key]!.shift(delta);
            frames[key] = next;
            await panels[key]
                ?.invokeMethod('position', {'x': next.left, 'y': next.top});
          }
        } finally {
          _movingGroup = false;
        }
      }
    }
    frames[panel] = bounds;
    if (snap && panel != 'main') {
      final target = snapPanel(bounds,
          active.entries.where((e) => e.key != panel).map((e) => e.value),
          distance: 12 * scale);
      if (target.topLeft != bounds.topLeft) {
        frames[panel] = target;
        await panels[panel]
            ?.invokeMethod('position', {'x': target.left, 'y': target.top});
      }
    }
  }

  @override
  void onWindowMove() {
    _moveTimer?.cancel();
    _moveTimer =
        Timer(const Duration(milliseconds: 70), () => _reportMoved(snap: true));
  }

  @override
  void onWindowMoved() {
    _moveTimer?.cancel();
    unawaited(_reportMoved(snap: true));
  }

  @override
  void onWindowResize() {
    // GTK sends resize events without a separate end-of-resize notification.
    if (!Platform.isLinux) return;
    if (kind == 'visualization') {
      unawaited(_reportVisualizationSurfaceChanged());
    }
    onWindowResized();
  }

  @override
  void onWindowResized() {
    if (auxiliary &&
        _started &&
        _canResizeAuxiliary &&
        _auxResizeOrigin == null) {
      _resizeTimer?.cancel();
      _resizeTimer = Timer(const Duration(milliseconds: 120),
          () => unawaited(_persistAuxiliarySize()));
      return;
    }
    if (kind == 'playlist' &&
        !shaded &&
        _dialogDepth == 0 &&
        _playlistGeometryDepth == 0 &&
        _playlistResizeOrigin == null) {
      _resizeTimer?.cancel();
      _resizeTimer = Timer(const Duration(milliseconds: 120),
          () => unawaited(_persistPlaylistHeight()));
    }
  }

  Future<void> _persistPlaylistHeight() async {
    if (!desktop ||
        !_started ||
        _closing ||
        shaded ||
        _dialogDepth > 0 ||
        _playlistGeometryDepth > 0 ||
        _playlistResizeOrigin != null) {
      return;
    }
    final ticket = _playlistResizeTicket;
    final persistenceScale = scale;
    final bounds = await windowManager.getBounds();
    if (_dialogDepth > 0 ||
        _closing ||
        _disposed ||
        shaded ||
        _playlistGeometryDepth > 0 ||
        _playlistResizeOrigin != null ||
        persistenceScale != scale ||
        ticket != _playlistResizeTicket) {
      return;
    }
    await command('playlistSize', {
      'width': bounds.width / persistenceScale,
      'height': bounds.height / persistenceScale
    });
    await _reportMoved(snap: false);
  }

  @override
  void onWindowClose() {
    unawaited(close());
  }

  @override
  void onWindowMinimize() {
    _minimized = true;
    if (isMain) unawaited(_vocals?.stop());
    if (kind == 'karaoke') unawaited(karaokeAction('vocal', {'op': 'disable'}));
    _syncRemoteKaraokeAnchor();
    if (auxiliary) _cancelAuxiliaryResize();
    if (isMain) {
      unawaited(visualizations?.suspend(true));
      _notify();
      _visibility.clear();
      for (final panel in panels.values) {
        unawaited(panel.hide());
      }
    }
  }

  @override
  void onWindowRestore() {
    _minimized = false;
    _syncRemoteKaraokeAnchor();
    if (isMain) {
      _notify();
      unawaited(_syncPanels());
    }
  }

  @override
  void onWindowFocus() {
    if (isMain &&
        desktop &&
        Platform.isWindows &&
        _started &&
        !_closing &&
        !_minimized) {
      unawaited(const MethodChannel('crossamp/lifecycle')
          .invokeMethod('raiseOwnedWindows'));
    }
  }

  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    if (!isMain) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('command', {'op': op, 'args': args});
      return;
    }
    if (op == 'micInterrupted' && args['system'] == true) {
      await _vocals?.interrupt(args['token'] as int, args['reason'].toString());
      return;
    }
    if (args['_karaokeTransport'] == true && controlling) return;
    if (op == 'karaokeAction' &&
        const {'vocal', 'package'}.contains(args['action']) &&
        args.containsKey('_deviceAccepts')) {
      return;
    }
    final remote = deviceLink?.remote;
    if (op == 'returnLocal') {
      remote?.leave();
      return;
    }
    if (remote != null &&
        remote.active &&
        !args.containsKey('_deviceAccepts') &&
        args['_focusInterruption'] != true &&
        args['_focusResume'] != true) {
      if (DeviceRemote.controls.contains(op)) {
        await remote.send(op, args);
        return;
      }
      if (const {
        'files',
        'folder',
        'stream',
        'sources',
        'mediaLibrary',
        'queueTools',
        'remove',
        'removeIndices',
        'clear',
        'reorder',
        'moveNext',
        'loadPlaylist',
        'radioCenter',
        'addStream',
        'addRadio',
        'savePlaylist',
        'eqPresetSave',
        'eqPresetDelete',
        'eqPresetApply',
        'transition',
        'karaoke',
        'visualization',
        'visualizationSettings'
      }.contains(op)) {
        await onDeviceLink?.call();
        return;
      }
    }
    if (const {
      'stop',
      'next',
      'previous',
      'clear',
      'remove',
      'removeIndices',
      'playIndex',
      'jumpTo',
      'loadPlaylist',
      'files',
      'folder'
    }.contains(op)) {
      _cancelKaraokeWork();
    }
    final transportIntent = const {
      'stop',
      'pause',
      'next',
      'previous',
      'play',
      'playIndex',
      'playPause',
      'jumpTo',
      'moveNext',
      'selectOutput',
      'seek',
      'clear',
      'files',
      'folder',
      'stream',
      'loadPlaylist',
      'addRadio',
      'addStream',
      'devicePrepare',
      'deviceDepart'
    }.contains(op);
    if (transportIntent) {
      _libraryQueueIntent++;
    }
    final intent = _libraryQueueIntent;
    final deviceGuard = args['_deviceAccepts'] as bool Function()?;
    final bool Function()? remoteGuard = deviceGuard == null
        ? null
        : () => !_disposed && !_closing && deviceGuard();
    bool accepts() =>
        !_disposed &&
        !_closing &&
        intent == _libraryQueueIntent &&
        remoteGuard?.call() != false;
    try {
      if (Platform.isAndroid &&
          transportIntent &&
          args['_focusInterruption'] != true &&
          args['_focusResume'] != true) {
        // Invalidate a queued focus recovery before this user transport waits
        // behind an import/native operation in the owner lane.
        await AndroidRuntime.cancelFocusRecovery();
      }
      if ((op == 'stream' || op == 'addStream') &&
          owner?.remoteSourcesSupported == false) {
        await showSystemMessage(owner!.remoteSourceUnavailableReason ??
            'Remote playback is unavailable on this platform.');
        return;
      }
      if ((op == 'files' ||
              op == 'folder' ||
              op == 'stream' ||
              op == 'loadPlaylist') &&
          !args.containsKey('addMode') &&
          !args.containsKey('autoplay')) {
        await _chooseAddMode(op);
        return;
      }
      switch (op) {
        case 'karaoke':
          await showAuxiliary('karaoke');
          break;
        case 'karaokeAction':
          await _karaokeAction(args['action'] as String,
              Map<String, dynamic>.from(args['values'] as Map? ?? {}));
          break;
        case 'deviceLink':
          await onDeviceLink?.call();
          break;
        case 'devicePrepare':
          (args['result'] as Map)['accepts'] = accepts;
          break;
        case 'deviceAppend':
          await owner!.importTracks((args['tracks'] as List).cast<TrackItem>(),
              mode: SourceAddMode.appendKeepState, accepts: accepts);
          break;
        case 'deviceDepart':
          (args['result'] as Map)['accepts'] = accepts;
          (args['result'] as Map)['playback'] = await owner!.departDevice(
              (args['paths'] as List).cast<String>(),
              expectedCurrent: args['current'] as String?,
              accepts: accepts);
          break;
        case 'deviceResume':
          await owner!.resumeDevice((args['tracks'] as List).cast<TrackItem>(),
              args['index'] as int, args['ms'] as int, args['status'] as String,
              accepts: accepts);
          break;
        case 'visualization':
          await _toggleAuxiliary('visualization');
          break;
        case 'visualizationSettings':
          await _toggleAuxiliary('visualizationSettings');
          break;
        case 'showAuxiliary':
          await showAuxiliary(args['panel'] as String);
          break;
        case 'systemLogs':
          await _toggleAuxiliary('systemLogs');
          break;
        case 'clearLogs':
          systemLog.clear();
          data = _sessionState();
          _broadcast();
          _notify();
          break;
        case 'auxiliarySize':
          final panel = args['panel'] as String;
          if (!auxiliaryKinds.contains(panel)) break;
          final minimum = minimumAuxiliarySize(panel);
          _auxSizes[panel] = Size(
              (args['width'] as num).toDouble().clamp(minimum.width, 4096),
              (args['height'] as num).toDouble().clamp(minimum.height, 4096));
          if (panel == 'visualization') {
            visualizations!.width = _auxSizes[panel]!.width.round();
            visualizations!.height = _auxSizes[panel]!.height.round();
            await visualizations!.save();
            await _bindVisualization();
          }
          data = _sessionState();
          _broadcast();
          _notify();
          break;
        case 'visualizationAction':
          await _visualizationAction(args['action'] as String,
              Map<String, dynamic>.from(args['values'] as Map? ?? {}));
          break;
        case 'menu':
          await openMenu();
          break;
        case 'about':
          await onAbout?.call();
          break;
        case 'radioCenter':
          await onRadioCenter?.call();
          break;
        case 'mediaLibrary':
          await onMediaLibrary?.call();
          break;
        case 'queueTools':
          await onQueueTools?.call();
          break;
        case 'systemControls':
          await onSystemControls?.call();
          break;
        case 'show':
          _trayHidden = false;
          await systemControls?.show();
          await _syncPanels();
          break;
        case 'hideToTray':
          // A route closes through the geometry lane. Hide only after its
          // original bounds/panels have been restored, then suspend later sync.
          await _playlistGeometryWrites;
          _trayHidden = true;
          await _vocals?.stop();
          try {
            await visualizations?.suspend(true);
            await systemControls?.hideToTray();
          } catch (_) {
            _trayHidden = false;
            rethrow;
          }
          break;
        case 'selectOutput':
          await owner!.selectOutput(args['id'] as String?);
          break;
        case 'addRadio':
          final station = RadioStation.fromJson(
              Map<String, dynamic>.from(args['station'] as Map));
          _radioStations[station.source.wire] = station;
          await owner!.addSource(station.source,
              title: station.name, mode: SourceAddMode.fromArguments(args));
          break;
        case 'sources':
          await openSourceMenu();
          break;
        case 'exit':
          await closeAll();
          break;
        case 'play':
          if (owner!.tracks.isEmpty && args['system'] != true) {
            await openSourceMenu();
          } else {
            await owner!.play(
                accepts: args['_focusResume'] == true ? accepts : remoteGuard);
          }
          break;
        case 'playPause':
          await owner!.playPause(accepts: remoteGuard);
          break;
        case 'pause':
          await owner!.pause(accepts: remoteGuard);
          break;
        case 'stop':
          await owner!.stop(accepts: remoteGuard);
          break;
        case 'previous':
          await owner!.previous(accepts: remoteGuard);
          break;
        case 'next':
          await owner!.next(accepts: remoteGuard);
          break;
        case 'seek':
          await owner!.seek(Duration(milliseconds: (args['ms'] as num).toInt()),
              accepts: remoteGuard);
          break;
        case 'volume':
          await owner!.setVolume((args['value'] as num).toDouble(),
              accepts: remoteGuard);
          break;
        case 'balance':
          await owner!.setBalance((args['value'] as num).toDouble(),
              accepts: remoteGuard);
          break;
        case 'loadPlaylist':
          if (Platform.isAndroid) {
            final selected =
                AndroidRuntime.paths(await AndroidRuntime.pick('playlistTree'))
                    .where((name) =>
                        RegExp(r'\.(m3u8?|pls)$', caseSensitive: false)
                            .hasMatch(name))
                    .toList();
            if (selected.isNotEmpty) {
              if (selected.length != 1) {
                throw const FormatException(
                    'Choose a folder containing one playlist and its audio files.');
              }
              final imported =
                  await const PlaylistCodec().read(File(selected.single));
              for (final track in imported) {
                if (!track.source.isRemote &&
                    !await File(track.source.locator).exists()) {
                  throw const FormatException(
                      'The selected folder does not contain all referenced audio. Choose their common parent folder.');
                }
              }
              await owner!.importTracks(imported,
                  mode: SourceAddMode.fromArguments(args), accepts: accepts);
            }
            break;
          }
          final picked = await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['m3u', 'm3u8', 'pls'],
              dialogTitle: 'Open Winamp playlist');
          final path = picked?.files.single.path;
          if (path != null) {
            final imported = await const PlaylistCodec().read(File(path));
            await owner!.importTracks(imported,
                mode: SourceAddMode.fromArguments(args), accepts: accepts);
          }
          break;
        case 'savePlaylist':
          final format = args['format'] as String?;
          if (format == null && desktop) {
            await menus.popUpContextualMenu(menus.Menu(items: [
              for (final extension in ['m3u8', 'm3u', 'pls'])
                menus.MenuItem(
                    label: extension == 'm3u8'
                        ? 'M3U8 · Unicode'
                        : '${extension.toUpperCase()} · Windows-1250',
                    onClick: (_) =>
                        command('savePlaylist', {'format': extension}))
            ]));
            break;
          }
          final extension = format ?? 'm3u8';
          if (!['m3u8', 'm3u', 'pls'].contains(extension)) {
            throw const FormatException('Unknown playlist format.');
          }
          if (Platform.isAndroid) {
            final bytes = const PlaylistCodec().encode(owner!.tracks,
                relativeLocalPaths: false,
                destinationPath: File.fromUri(owner!.storage.parent.uri
                        .resolve('playlist.$extension'))
                    .path);
            await FilePicker.platform.saveFile(
                dialogTitle: 'Save Winamp playlist',
                fileName: 'playlist.$extension',
                type: FileType.custom,
                allowedExtensions: [extension],
                bytes: bytes);
            break;
          }
          final path = await FilePicker.platform.saveFile(
              dialogTitle: 'Save Winamp playlist',
              fileName: 'playlist.$extension',
              type: FileType.custom,
              allowedExtensions: [extension]);
          if (path != null) {
            final destination =
                RegExp(r'\.(m3u8|m3u|pls)$', caseSensitive: false)
                        .hasMatch(path)
                    ? path
                    : '$path.$extension';
            final bytes = const PlaylistCodec().encode(
                List<TrackItem>.of(owner!.tracks),
                destinationPath: destination);
            final temporary = File(
                '$destination.crossamp-${DateTime.now().microsecondsSinceEpoch}.tmp');
            try {
              await temporary.writeAsBytes(bytes, flush: true);
              await temporary.rename(destination);
            } catch (_) {
              if (await temporary.exists()) await temporary.delete();
              rethrow;
            }
          }
          break;
        case 'files':
          await _pickFiles(
              mode: SourceAddMode.fromArguments(args), accepts: accepts);
          break;
        case 'stream':
          if (onAddStream == null) {
            throw StateError('The Add stream dialog is not available yet.');
          }
          await onAddStream!(SourceAddMode.fromArguments(args));
          break;
        case 'addStream':
          final kind = args['kind'];
          if (kind != SourceKind.httpMedia.name &&
              kind != SourceKind.liveStream.name) {
            throw const FormatException('Unknown remote source kind.');
          }
          await owner!.addSource(
              MediaSource.remote(args['url'] as String,
                  kind: kind == SourceKind.httpMedia.name
                      ? SourceKind.httpMedia
                      : SourceKind.liveStream),
              mode: SourceAddMode.fromArguments(args));
          break;
        case 'folder':
          final mode = SourceAddMode.fromArguments(args);
          if (Platform.isAndroid) {
            final paths =
                AndroidRuntime.paths(await AndroidRuntime.pick('audioTree'));
            if (accepts()) {
              await owner!.addFiles(paths, mode: mode, accepts: accepts);
            }
            break;
          }
          final path = await FilePicker.platform
              .getDirectoryPath(dialogTitle: 'Add music folder');
          if (path != null && accepts()) {
            await owner!.addFolder(path, mode: mode, accepts: accepts);
          }
          break;
        case 'skin':
          if (Platform.isAndroid) {
            final selected =
                AndroidRuntime.paths(await AndroidRuntime.pick('skin'));
            if (selected.isNotEmpty) await loadSkin(selected.single);
            break;
          }
          final picked = await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['wsz'],
              dialogTitle: 'Open Winamp skin');
          if (picked?.files.single.path != null) {
            await loadSkin(picked!.files.single.path!);
          }
          break;
        case 'defaultSkin':
          await loadSkin(null);
          break;
        case 'playlist':
          owner!.setPanel('playlist', !owner!.playlistVisible);
          break;
        case 'equalizer':
          owner!.setPanel('equalizer', !owner!.eqVisible);
          break;
        case 'hide':
          final panel = args['panel'] as String;
          if (auxiliaryKinds.contains(panel)) {
            await _hideAuxiliary(panel);
          } else {
            owner!.setPanel(panel, false);
          }
          break;
        case 'playIndex':
          await owner!.playIndex((args['index'] as num).toInt());
          break;
        case 'jumpTo':
          await owner!.jumpTo(args['path'] as String, accepts: remoteGuard);
          break;
        case 'moveNext':
          await owner!.moveNext((args['index'] as num).toInt(),
              expectedPath: args['path'] as String);
          break;
        case 'remove':
          await owner!.remove((args['index'] as num).toInt());
          break;
        case 'removeIndices':
          await owner!.removeIndices((args['indices'] as List).cast<int>(),
              expectedPaths: (args['paths'] as List?)?.cast<String>(),
              accepts: remoteGuard);
          break;
        case 'reorder':
          await owner!.reorder(
              (args['old'] as num).toInt(), (args['new'] as num).toInt(),
              accepts: remoteGuard);
          break;
        case 'clear':
          await owner!.clear();
          break;
        case 'shuffle':
          await owner!.toggleShuffle(accepts: remoteGuard);
          break;
        case 'repeat':
          await owner!.toggleRepeat(accepts: remoteGuard);
          break;
        case 'transition':
          final wire = args['mode'];
          if (wire != null &&
              !TransitionMode.values.any((m) => m.wire == wire)) {
            throw ArgumentError('Unknown transition mode');
          }
          final duration = args['durationMs'];
          if (duration != null && duration is! int) {
            throw ArgumentError('Invalid transition duration');
          }
          await owner!.setTransition(
              mode: wire == null ? null : TransitionMode.parse(wire),
              durationMs: duration as int?);
          break;
        case 'scale':
          owner!.setScale((args['value'] as num).toDouble());
          break;
        case 'playlistHeight':
          owner!.setPlaylistHeight((args['value'] as num).toDouble());
          break;
        case 'playlistSize':
          owner!.setPlaylistSize((args['width'] as num).toDouble(),
              (args['height'] as num).toDouble());
          break;
        case 'reportError':
          owner!.reportError(args['message'] as String);
          break;
        case 'eq':
          await owner!.setEqualizer(
              enabled: args['enabled'] as bool?,
              gain: (args['gain'] as num?)?.toDouble(),
              band: (args['band'] as num?)?.toInt(),
              preampDb: (args['preamp'] as num?)?.toDouble(),
              reset: args['reset'] == true,
              accepts: remoteGuard);
          break;
        case 'eqPresetApply':
          await owner!.applyEqualizerPreset(args['name'] as String);
          break;
        case 'eqPresetSave':
          await owner!.saveEqualizerPreset(args['name'] as String,
              overwrite: args['overwrite'] == true);
          break;
        case 'eqPresetDelete':
          await owner!.deleteEqualizerPreset(args['name'] as String);
          break;
        case 'dismiss':
          owner!.dismissError();
          break;
        case 'dismissTransitionNotice':
          owner!.dismissTransitionNotice(
              expectedRevision: (args['revision'] as num?)?.toInt());
          break;
        case 'messageDetails':
          await showSystemMessage(args['text'] as String);
          break;
        case 'lastTransitionNotice':
          final message = owner!.latestTransitionNotice;
          if (message != null) await showSystemMessage(message);
          break;
        case 'lastError':
          final message = owner!.latestError;
          if (message != null) await showSystemMessage(message);
          break;
        case 'attach':
          await attachPanels();
          break;
      }
    } catch (e) {
      owner!.reportError(e);
    }
  }

  Future<void> _chooseAddMode(String op) async {
    if (desktop) {
      await menus.popUpContextualMenu(menus.Menu(items: [
        menus.MenuItem(label: 'Add mode', disabled: true),
        menus.MenuItem.separator(),
        for (final mode in SourceAddMode.values)
          menus.MenuItem(
              label: mode.label,
              onClick: (_) => command(op, {'addMode': mode.name})),
      ]));
    } else {
      final mode = await onChooseAddMode?.call();
      if (mode != null && !_disposed) {
        await command(op, {'addMode': mode.name});
      }
    }
  }

  Future<void> _pickFiles(
      {required SourceAddMode mode, bool Function()? accepts}) async {
    if (Platform.isAndroid) {
      final paths = AndroidRuntime.paths(await AndroidRuntime.pick('audio'));
      if (accepts?.call() != false) {
        await owner!.addFiles(paths, mode: mode, accepts: accepts);
      }
      return;
    }
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions:
            PlayerController.extensions.map((e) => e.substring(1)).toList(),
        allowMultiple: true,
        dialogTitle: 'Open local audio');
    if (picked != null && accepts?.call() != false) {
      await owner!.addFiles(picked.paths.whereType<String>().toList(),
          mode: mode, accepts: accepts);
    }
  }

  Future<void> attachPanels() async {
    if (_movingGroup) return;
    _movingGroup = true;
    try {
      final main = await windowManager.getBounds();
      final sizes = <String, Size>{};
      for (final kind in ['equalizer', 'playlist', ...auxiliaryKinds]) {
        final panel = panels[kind];
        if (panel == null ||
            !panelVisible(kind) ||
            !_presentable.contains(kind)) {
          continue;
        }
        final bounds = await panel.invokeMethod<Map>('bounds');
        if (bounds != null) {
          sizes[kind] = _rect(Map<String, dynamic>.from(bounds)).size;
        }
      }
      final area = await _monitorWorkArea();
      if (area == null) {
        frames['main'] = main;
        var y = main.bottom;
        for (final entry in sizes.entries) {
          final bounds = Rect.fromLTWH(
              main.left, y, entry.value.width, entry.value.height);
          frames[entry.key] = bounds;
          await panels[entry.key]
              ?.invokeMethod('position', {'x': bounds.left, 'y': bounds.top});
          y = bounds.bottom;
        }
        return;
      }
      final attached = attachedPanelBounds(
          main, sizes, _rect(Map<String, dynamic>.from(area)));
      await _setPosition(attached['main']!.topLeft);
      final actualMain = await windowManager.getBounds();
      final correction = actualMain.topLeft - attached['main']!.topLeft;
      frames['main'] = actualMain;
      for (final entry in attached.entries) {
        if (entry.key == 'main') continue;
        final target = entry.value.shift(correction);
        await panels[entry.key]
            ?.invokeMethod('position', {'x': target.left, 'y': target.top});
        final actual = await panels[entry.key]?.invokeMethod<Map>('bounds');
        if (actual != null) {
          frames[entry.key] = _rect(Map<String, dynamic>.from(actual));
        }
      }
    } finally {
      _movingGroup = false;
    }
  }

  /// Shared source actions keep the Open button and player menu consistent.
  menus.Menu buildSourceMenu() => menus.Menu(items: [
        menus.MenuItem(
            label: 'Open audio files...  Ctrl+O',
            onClick: (_) => command('files')),
        menus.MenuItem(
            label: 'Add music folder...', onClick: (_) => command('folder')),
        menus.MenuItem(
            label: owner?.remoteSourcesSupported == false
                ? 'Streams unavailable on Android…'
                : 'Add stream...',
            onClick: (_) => command('stream')),
        menus.MenuItem(
            label: 'Open playlist (M3U / M3U8 / PLS)...',
            onClick: (_) => command('loadPlaylist')),
        menus.MenuItem(
            label: 'Radio center...', onClick: (_) => command('radioCenter')),
        menus.MenuItem(
            label: 'Media library...', onClick: (_) => command('mediaLibrary')),
      ]);

  Future<void> openSourceMenu() async {
    if (!isMain) {
      await command('sources');
      return;
    }
    if (!desktop) {
      await onChooseSource?.call();
      return;
    }
    await menus.popUpContextualMenu(buildSourceMenu());
  }

  /// Reused by the player menu and the mobile More entry point.
  menus.Menu buildTransitionMenu() => menus.Menu(items: [
        if (data['karaokeActive'] == true)
          menus.MenuItem(
              label: 'Karaoke uses Original (session override)',
              disabled: true),
        for (final mode in TransitionMode.values)
          menus.MenuItem.checkbox(
              label: mode.label,
              toolTip: mode.description,
              checked: transitionMode == mode,
              onClick: (_) => command('transition', {'mode': mode.wire})),
        menus.MenuItem.separator(),
        menus.MenuItem.submenu(
            label: 'Transition length',
            submenu: menus.Menu(items: [
              for (final duration in transitionDurationsMs)
                menus.MenuItem.checkbox(
                    label:
                        duration == 0 ? 'Auto' : '${duration ~/ 1000} seconds',
                    toolTip: duration == 0 ? autoTransitionDescription : null,
                    checked: transitionDurationMs == duration,
                    onClick: (_) =>
                        command('transition', {'durationMs': duration})),
            ])),
      ]);

  menus.Menu buildAppearanceMenu() => menus.Menu(items: [
        menus.MenuItem(
            label: 'Load Winamp skin...  Ctrl+K',
            onClick: (_) => command('skin')),
        menus.MenuItem(
            label: 'Use CrossAmp default skin',
            onClick: (_) => command('defaultSkin')),
      ]);

  /// Menu state comes from the owner broadcast, including auxiliary windows.
  menus.Menu buildMenu() {
    item(String label, String op, [Map<String, dynamic> args = const {}]) =>
        menus.MenuItem(label: label, onClick: (_) => command(op, args));
    return menus.Menu(items: [
      if (controlling) item('Return to local player', 'returnLocal'),
      if (!controlling) ...buildSourceMenu().items!,
      item('Save playlist (M3U8 / M3U / PLS)...', 'savePlaylist'),
      item('Queue · search and jump...', 'queueTools'),
      item('Karaoke · offline lyrics and stage...', 'karaoke'),
      item(
          deviceLink?.link.isListening == true
              ? 'Device link · enabled, ${deviceLink!.link.peers.length} paired...'
              : 'Device link · pair and transfer...',
          'deviceLink'),
      if (Platform.isWindows || Platform.isAndroid)
        item('System controls · output and sleep timer...', 'systemControls'),
      if (data['latestError'] != null)
        item('Last error details...', 'lastError'),
      if (data['latestTransitionNotice'] != null)
        item('Last transition details...', 'lastTransitionNotice'),
      menus.MenuItem.separator(),
      menus.MenuItem.submenu(
          label: 'Transition between tracks', submenu: buildTransitionMenu()),
      menus.MenuItem.separator(),
      ...buildAppearanceMenu().items!,
      menus.MenuItem.separator(),
      menus.MenuItem.checkbox(
          label: 'Equalizer',
          checked: flag('eqVisible'),
          onClick: (_) => command('equalizer')),
      menus.MenuItem.checkbox(
          label: 'Playlist',
          checked: flag('playlistVisible'),
          onClick: (_) => command('playlist')),
      if (Platform.isWindows || _linuxVisualizations || Platform.isAndroid) ...[
        menus.MenuItem.checkbox(
            label: 'Visualisation',
            checked: (data['auxVisible'] as Map?)?['visualization'] == true,
            onClick: (_) => command('visualization')),
        menus.MenuItem.checkbox(
            label: 'Visualization Settings',
            checked:
                (data['auxVisible'] as Map?)?['visualizationSettings'] == true,
            onClick: (_) => command('visualizationSettings')),
      ],
      menus.MenuItem.checkbox(
          label: 'System Logs',
          checked: (data['auxVisible'] as Map?)?['systemLogs'] == true,
          onClick: (_) => command('systemLogs')),
      menus.MenuItem.separator(),
      if (desktop) ...[
        item('Attach panels', 'attach'),
        item(scale == 1 ? 'Double size (2x)' : 'Original size (1x)', 'scale',
            {'value': scale == 1 ? 2 : 1}),
        menus.MenuItem.separator(),
      ],
      item('About CrossAmp · licenses & privacy', 'about'),
      menus.MenuItem(label: 'Exit CrossAmp', onClick: (_) => closeAll()),
    ]);
  }

  Future<void> openMenu() async {
    if (!isMain && desktop) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('command', {'op': 'menu'});
      return;
    }
    if (!desktop) {
      await onOpenMenu?.call();
      return;
    }
    await menus.popUpContextualMenu(buildMenu());
  }

  Future<Uint8List> capture() async {
    final boundary =
        captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> close() async {
    if (auxiliary) _cancelAuxiliaryResize();
    if (isMain) {
      await closeAll();
    } else {
      await command('hide', {'panel': kind});
    }
  }

  Future<void> closeAll({void Function(String)? trace}) async {
    _libraryQueueIntent++;
    if (!isMain) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('command', {'op': 'exit'});
      return;
    }
    if (_closing) return;
    _closing = true;
    await _vocals?.stop();
    await _karaokePackages?.close();
    trace?.call('start');
    // Closing a child through its Dart channel can wait forever if that engine
    // never started. The main native event loop owns process shutdown, so it
    // must not depend on acknowledgements from auxiliary engines.
    // Stop is queued after startup and pending setting changes. Capture the
    // persisted state only after those commands have committed.
    Future<void> finishResource(
        String resource, Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        systemLog.add('shutdown', '$resource: $error', level: 'error');
        trace?.call('saveOrCloseFailed: $resource: $error');
      }
    }

    try {
      _cancelKaraokeWork();
      if (owner!.karaokeActive || owner!.karaokeStarting) {
        await finishResource('karaoke', () => owner!.exitKaraoke());
      }
      await finishResource(
          'player',
          () => owner!
              .stop(closing: true)
              .then((_) => owner!.save())
              .timeout(const Duration(seconds: 2), onTimeout: () {}));
      trace?.call('savedAndStopped');
      // One failed store must not bypass another store or audio teardown.
      await finishResource('history', () => owner!.flushListeningHistory());
      await finishResource('radio', () async => await radioLibrary?.flush());
      await finishResource('library', () async => await mediaLibrary?.flush());
      await finishResource(
          'device link', () async => await deviceLink?.close());
      await finishResource(
          'system controls', () async => await systemControls?.close());
      await finishResource(
          'visualizations',
          () async => await visualizations
              ?.close()
              .timeout(const Duration(seconds: 3)));
    } finally {
      if (desktop && (Platform.isWindows || Platform.isLinux)) {
        await const MethodChannel('crossamp/lifecycle')
            .invokeMethod('shutdown');
      } else if (desktop) {
        await windowManager.destroy();
      } else if (Platform.isAndroid) {
        // The application engine survives Activity exit for the media session.
        // A subsequent launcher open reuses this stopped owner and its UI.
        _closing = false;
        await SystemNavigator.pop();
      }
    }
    trace?.call('nativeReturned');
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_vocals?.stop());
    unawaited(_karaokePackages?.close());
    _featureHost?.dispose();
    _deviceLinkFeature?.dispose();
    _remoteKaraokeAnchor?.dispose();
    _stageKaraokeTicket++;
    _stageKaraokeCancellation?.cancel();
    _cancelKaraokeWork();
    _lrclibClient?.dispose();
    _mobileViewportTimer?.cancel();
    _cancelAuxiliaryResize();
    visualizations?.dispose();
    radioLibrary?.dispose();
    mediaLibrary?.dispose();
    systemControls?.dispose();
    deviceLink?.dispose();
    _playlistResizeTicket++;
    _playlistResizeOrigin = null;
    _moveTimer?.cancel();
    _resizeTimer?.cancel();
    _skinErrorTimer?.cancel();
    owner?.removeListener(_ownerChanged);
    if (isMain) {
      owner?.onListeningRecord = null;
      owner?.onKaraokeAnchor = null;
    }
    if (desktop) windowManager.removeListener(this);
    super.dispose();
  }
}
