// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'collection_file_editor.dart';
import 'device_link_feature.dart';
import 'media_library.dart';
import 'player_controller.dart';
import 'player_session.dart';
import 'radio_catalog.dart';

/// Dispatch for the owner's existing feature services. Native child engines
/// carry only typed snapshots and commands; they never open owner persistence.
class PlayerFeatureHost {
  PlayerFeatureHost(this.session, {CollectionFileEditor? fileEditor})
      : _fileEditor = fileEditor ?? CollectionFileEditor();
  final PlayerSession session;
  final CollectionFileEditor _fileEditor;
  DeviceLinkFeatureHost? _deviceLink;

  Future<Map<String, dynamic>> handle(
      String feature, String operation, Map<String, dynamic> args) async {
    switch (feature) {
      case 'mediaLibrary':
        return _media(operation, args);
      case 'radioCenter':
        return _radio(operation, args);
      case 'systemControls':
        return _system(operation, args);
      case 'deviceLink':
        return (_deviceLink ??=
                DeviceLinkFeatureHost(session.ensureDeviceLink()))
            .handle(operation, args);
      default:
        throw ArgumentError.value(feature, 'feature');
    }
  }

  Future<Map<String, dynamic>> _media(
      String operation, Map<String, dynamic> args) async {
    final library = await session.ensureMediaLibrary();
    Object? result;
    switch (operation) {
      case 'snapshot':
        return library.featureSnapshot(
            since: (args['revision'] as num?)?.toInt());
      case 'pickSource':
        await session.addLibrarySource();
      case 'addSource':
        await library.addSource(
            locator: args['locator'] as String,
            name: args['name'] as String,
            android: args['android'] == true);
      case 'removeSource':
        await library.removeSource(args['id'] as String);
      case 'rescan':
        await library.rescan(
            sourceId: args['sourceId'] as String?,
            force: args['force'] == true);
      case 'toggleFavorite':
        await library.toggleFavorite(args['id'] as String);
      case 'setRating':
        await library.setRating(
            args['id'] as String, (args['rating'] as num).toInt());
      case 'savePlaylist':
        result = await library.savePlaylist(
            args['name'] as String, (args['ids'] as List).cast<String>(),
            id: args['id'] as String?);
      case 'deletePlaylist':
        await library.deletePlaylist(args['id'] as String);
      case 'saveSmartList':
        result = await library.saveSmartList(
            args['name'] as String,
            (args['rules'] as List)
                .map((r) =>
                    SmartRule.fromJson(Map<String, dynamic>.from(r as Map)))
                .toList(),
            id: args['id'] as String?,
            matchAll: args['matchAll'] != false,
            order: SmartOrder.values.byName(args['order'] as String),
            limit: (args['limit'] as num).toInt());
      case 'deleteSmartList':
        await library.deleteSmartList(args['id'] as String);
      case 'relink':
        await library.relink(
            args['missingId'] as String, args['replacementId'] as String);
      case 'prepareTracks':
        result =
            (await library.prepareTracks((args['ids'] as List).cast<String>()))
                .map((t) => t.toJson())
                .toList();
      case 'queue':
        await session.queueLibraryTracks((args['ids'] as List).cast<String>(),
            SourceAddMode.values.byName(args['addMode'] as String));
      case 'recordListening':
        await library.recordListening(
            trackId: args['trackId'] as String,
            occurrenceId: args['occurrenceId'] as String,
            outcome: args['outcome'] as String,
            startedAt: DateTime.parse(args['startedAt'] as String),
            endedAt: DateTime.parse(args['endedAt'] as String),
            listenedMs: (args['listenedMs'] as num).toInt());
      case 'authorizeWrite':
      case 'restoreWrite':
      case 'writeTags':
        final track = library.track(args['id'] as String);
        if (track == null ||
            track.locator != args['locator'] ||
            track.nativeId != args['nativeId']) {
          throw StateError('The selected library track has changed.');
        }
        if (operation == 'authorizeWrite') {
          await _fileEditor.authorizeWrite(track);
        } else if (operation == 'restoreWrite') {
          await _fileEditor.restoreWrite(track);
        } else {
          await _fileEditor.writeTags(track,
              title: args['title'] as String,
              artist: args['artist'] as String,
              album: args['album'] as String,
              genre: args['genre'] as String,
              year: (args['year'] as num?)?.toInt(),
              artworkPath: args['artworkPath'] as String?,
              removeArtwork: args['removeArtwork'] == true);
        }
      default:
        throw ArgumentError.value(operation, 'operation');
    }
    return {...library.featureSnapshot(), 'result': result};
  }

  Future<Map<String, dynamic>> _radio(
      String operation, Map<String, dynamic> args) async {
    final library = await session.ensureRadioLibrary();
    switch (operation) {
      case 'snapshot':
        return library.featureSnapshot(
            since: (args['revision'] as num?)?.toInt());
      case 'toggleFavorite':
        await library.toggleFavorite(RadioStation.fromJson(
            Map<String, dynamic>.from(args['station'] as Map)));
      case 'recordPlayed':
        await library.recordPlayed(RadioStation.fromJson(
            Map<String, dynamic>.from(args['station'] as Map)));
      case 'saveManual':
        await library.saveManual(RadioStation.fromJson(
            Map<String, dynamic>.from(args['station'] as Map)));
      case 'removeManual':
        await library.removeManual(args['id'] as String);
      case 'clearHistory':
        await library.clearHistory();
      case 'add':
        await session.command('addRadio', args);
      default:
        throw ArgumentError.value(operation, 'operation');
    }
    return {...library.featureSnapshot(), 'error': session.owner!.error};
  }

  Future<Map<String, dynamic>> _system(
      String operation, Map<String, dynamic> args) async {
    final controls = session.systemControls;
    if (controls == null) throw StateError('System controls have not started.');
    switch (operation) {
      case 'snapshot':
        break;
      case 'outputs':
        final outputs = await session.owner!.outputDevices();
        return {
          ...controls.featureSnapshot(),
          'outputs': [
            for (final o in outputs)
              {'id': o.id, 'name': o.name, 'isDefault': o.isDefault}
          ]
        };
      case 'configureHotkeys':
        await controls.configureHotkeys(args['enabled'] == true);
      case 'setSleepTimer':
        await controls.setSleepTimer(
            Duration(milliseconds: (args['durationMs'] as num).toInt()));
      case 'cancelSleepTimer':
        await controls.cancelSleepTimer();
      case 'hideToTray':
        await controls.hideToTray();
      case 'show':
        await controls.show();
      default:
        throw ArgumentError.value(operation, 'operation');
    }
    return controls.featureSnapshot();
  }

  void dispose() => _deviceLink?.dispose();
}
