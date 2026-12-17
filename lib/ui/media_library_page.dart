// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../services/media_library.dart';
import '../services/collection_file_editor.dart';
import '../services/player_controller.dart';
import 'collection_dialogs.dart';
import 'feature_chrome.dart';

class MediaLibraryPage extends StatefulWidget {
  const MediaLibraryPage(
      {super.key,
      required this.library,
      required this.onAddSource,
      required this.onQueue,
      this.fileEditor});
  final MediaLibrary library;
  final Future<void> Function() onAddSource;
  final Future<void> Function(List<String>, SourceAddMode) onQueue;
  final CollectionFileEditor? fileEditor;
  @override
  State<MediaLibraryPage> createState() => _MediaLibraryPageState();
}

class _MediaLibraryPageState extends State<MediaLibraryPage> {
  MediaLibrary get library => widget.library;
  final _search = TextEditingController();
  final _selection = <String>{};
  LibraryView _view = LibraryView.tracks;
  LibrarySort _sort = LibrarySort.title;
  String? _group, _playlist, _smart, _error;
  String _query = '';
  bool _busy = false;
  Timer? _searchDelay;
  List<String> _selectedIds() {
    if (_playlist == null) return _selection.toList();
    final list = library.playlists.where((p) => p.id == _playlist).firstOrNull;
    if (list == null) return [];
    return [
      for (var i = 0; i < list.trackIds.length; i++)
        if (_selection.contains('playlist:$i')) list.trackIds[i]
    ];
  }

  @override
  void dispose() {
    _searchDelay?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changeView(LibraryView view, {String? playlist, String? smart}) {
    setState(() {
      _view = view;
      _group = null;
      _playlist = playlist;
      _smart = smart;
      _selection.clear();
      _sort = playlist == null ? LibrarySort.title : LibrarySort.recentlyAdded;
    });
  }

  String _label(LibraryView view) => switch (view) {
        LibraryView.tracks => 'Tracks',
        LibraryView.artists => 'Artists',
        LibraryView.albums => 'Albums',
        LibraryView.genres => 'Genres',
        LibraryView.years => 'Years',
        LibraryView.favorites => 'Favorites',
        LibraryView.unavailable => 'Unavailable',
        LibraryView.duplicates => 'Possible duplicates'
      };
  String _sortLabel(LibrarySort sort) => switch (sort) {
        LibrarySort.title => 'Title',
        LibrarySort.artist => 'Artist',
        LibrarySort.album => 'Album',
        LibrarySort.year => 'Year',
        LibrarySort.recentlyAdded =>
          _playlist == null ? 'Index order' : 'Playlist order'
      };
  Future<String?> _name(String title, {String initial = ''}) async {
    final control = TextEditingController(text: initial);
    try {
      final route = DialogRoute<String>(
          context: context,
          builder: (context) => CrossAmpDialog(
                  title: Text(title),
                  content: TextField(
                      controller: control,
                      autofocus: true,
                      maxLength: 100,
                      decoration:
                          const InputDecoration(labelText: 'Playlist name'),
                      onSubmitted: (v) {
                        if (v.trim().isNotEmpty) Navigator.pop(context, v);
                      }),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, control.text),
                        child: const Text('Save'))
                  ]));
      final result = await Navigator.of(context).push(route);
      await route.completed;
      return result;
    } finally {
      control.dispose();
    }
  }

  Future<void> _smartAction(String action) async {
    final list = library.smartLists.where((l) => l.id == _smart).firstOrNull;
    if (list == null) return;
    if (action == 'edit') {
      await _run(() async {
        await editSmartPlaylist(context, library, initial: list);
      });
    } else {
      await _run(() async {
        await library.deleteSmartList(list.id);
        if (mounted) _changeView(LibraryView.tracks);
      });
    }
  }

  Future<void> _trackAction(String action, LibraryTrack track) =>
      _run(() async {
        switch (action) {
          case 'rating':
            await rateLibraryTrack(context, library, track);
          case 'tags':
            await editLibraryTags(context, library, track,
                editor: widget.fileEditor);
          case 'history':
            await showListeningHistory(context, library, trackId: track.id);
          case 'relink':
            await relinkLibraryTrack(context, library, track);
        }
      });

  Future<void> _saveSelection() async {
    final name = await _name('Save selected tracks');
    if (name == null || !mounted) return;
    await _run(() async {
      final id = await library.savePlaylist(name, _selectedIds());
      if (mounted) _changeView(LibraryView.tracks, playlist: id);
    });
  }

  Future<void> _playlistAction(String action) async {
    final list = library.playlists.where((p) => p.id == _playlist).firstOrNull;
    if (list == null) return;
    if (action == 'rename') {
      final name = await _name('Rename playlist', initial: list.name);
      if (name == null || !mounted) return;
      await _run(() async {
        await library.savePlaylist(name, list.trackIds, id: list.id);
      });
    } else if (action == 'delete') {
      await _run(() async {
        await library.deletePlaylist(list.id);
        if (mounted) _changeView(LibraryView.tracks);
      });
    } else if (action == 'remove') {
      await _run(() async {
        await library.savePlaylist(
            list.name,
            [
              for (var i = 0; i < list.trackIds.length; i++)
                if (!_selection.contains('playlist:$i')) list.trackIds[i]
            ],
            id: list.id);
        if (mounted) setState(_selection.clear);
      });
    }
  }

  Future<void> _addToPlaylist() async {
    final selected = await showDialog<String>(
        context: context,
        builder: (context) => CrossAmpSimpleDialog(
                title: const Text('Add selected tracks to playlist'),
                children: [
                  for (final list in library.playlists)
                    SimpleDialogOption(
                        onPressed: () => Navigator.pop(context, list.id),
                        child: Text(list.name))
                ]));
    if (selected == null || !mounted) return;
    await _run(() async {
      final list = library.playlists.firstWhere((p) => p.id == selected);
      await library.savePlaylist(
          list.name, [...list.trackIds, ..._selectedIds()],
          id: list.id);
    });
  }

  Widget _art(LibraryTrack t) {
    final fallback =
        Icon(Icons.music_note, color: Theme.of(context).colorScheme.primary);
    return SizedBox(
        width: 44,
        height: 44,
        child: t.artworkPath == null
            ? fallback
            : Image.file(File(t.artworkPath!),
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                cacheWidth: 88,
                cacheHeight: 88,
                errorBuilder: (_, __, ___) => fallback));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: library,
      builder: (context, _) {
        final rows = library.query(
            search: _query,
            view: _view,
            sort: _sort,
            group: _group,
            playlistId: _playlist,
            smartListId: _smart);
        final playlistRows =
            library.playlists.where((p) => p.id == _playlist).firstOrNull;
        final positions = <String, List<int>>{};
        if (playlistRows != null) {
          for (var i = 0; i < playlistRows.trackIds.length; i++) {
            positions.putIfAbsent(playlistRows.trackIds[i], () => []).add(i);
          }
        }
        final seen = <String, int>{};
        final selectionKeys = [
          for (final t in rows)
            if (playlistRows == null)
              t.id
            else
              'playlist:${positions[t.id]![seen.update(t.id, (n) => n + 1, ifAbsent: () => 0)]}'
        ];
        final grouped = _playlist == null &&
            _smart == null &&
            _group == null &&
            [
              LibraryView.artists,
              LibraryView.albums,
              LibraryView.genres,
              LibraryView.years
            ].contains(_view);
        final groups = <String, List<LibraryTrack>>{};
        if (grouped) {
          for (final t in rows) {
            groups
                .putIfAbsent(MediaLibrary.groupKey(t, _view), () => [])
                .add(t);
          }
        }
        final keys = groups.keys.toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final list =
            library.playlists.where((p) => p.id == _playlist).firstOrNull;
        return CrossAmpPage(
            title: 'Media library',
            actions: [
              IconButton(
                  tooltip: 'Listening history',
                  onPressed: _busy
                      ? null
                      : () =>
                          _run(() => showListeningHistory(context, library)),
                  icon: const Icon(Icons.history)),
              IconButton(
                  tooltip: 'Rescan all sources',
                  onPressed: _busy || library.scanning
                      ? null
                      : () => _run(() => library.rescan(force: true)),
                  icon: const Icon(Icons.refresh))
            ],
            body: SafeArea(
                child: CustomScrollView(
                    key: const PageStorageKey('media-library-scroll'),
                    slivers: [
                  SliverPadding(
                      padding: const EdgeInsets.all(16),
                      sliver: SliverList.list(children: [
                        if (_error ?? library.storageError ?? library.scanError
                            case final String error)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(error,
                                  style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error))),
                        TextField(
                            controller: _search,
                            decoration: const InputDecoration(
                                labelText: 'Search music',
                                hintText: 'Title, artist, album, genre or year',
                                prefixIcon: Icon(Icons.search)),
                            onChanged: (value) {
                              _searchDelay?.cancel();
                              _searchDelay =
                                  Timer(const Duration(milliseconds: 180), () {
                                if (mounted) setState(() => _query = value);
                              });
                            }),
                        const SizedBox(height: 12),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          for (final view in LibraryView.values)
                            ChoiceChip(
                                label: Text(_label(view)),
                                selected: _view == view &&
                                    _playlist == null &&
                                    _smart == null,
                                onSelected: (_) => _changeView(view)),
                          for (final playlist in library.playlists)
                            ChoiceChip(
                                label: Text(playlist.name),
                                selected: playlist.id == _playlist,
                                onSelected: (_) => _changeView(
                                    LibraryView.tracks,
                                    playlist: playlist.id)),
                          for (final smart in library.smartLists)
                            ChoiceChip(
                                avatar: const Icon(Icons.auto_awesome_mosaic,
                                    size: 16),
                                label: Text(smart.name),
                                selected: _smart == smart.id,
                                onSelected: (_) => _changeView(
                                    LibraryView.tracks,
                                    smart: smart.id)),
                          ActionChip(
                              avatar: const Icon(Icons.add, size: 16),
                              label: const Text('New smart list'),
                              onPressed: _busy
                                  ? null
                                  : () => _run(() async {
                                        final id = await editSmartPlaylist(
                                            context, library);
                                        if (id != null && mounted) {
                                          _changeView(LibraryView.tracks,
                                              smart: id);
                                        }
                                      }))
                        ]),
                        const SizedBox(height: 12),
                        if (_view == LibraryView.duplicates)
                          const Text(
                              'Possible duplicates share title, artist and a duration within two seconds. Compare their locations before making changes; no files are deleted.'),
                        ExpansionTile(
                            key: const PageStorageKey('library-sources'),
                            title: Text(
                                'Music sources (${library.sources.length})'),
                            subtitle: Text(library.scanning
                                ? 'Scanning… ${library.scannedCount} tracks indexed'
                                : 'Folders and Android document providers'),
                            children: [
                              Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                      onPressed: _busy || library.scanning
                                          ? null
                                          : () => _run(widget.onAddSource),
                                      icon: const Icon(
                                          Icons.create_new_folder_outlined),
                                      label: const Text('Add music source'))),
                              for (final source in library.sources)
                                ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(source.name),
                                    subtitle: Text(source.error ??
                                        '${source.trackIds.length} tracks · ${source.android ? 'Android SAF' : 'Folder'}'),
                                    trailing: PopupMenuButton<String>(
                                        tooltip: 'Source actions',
                                        enabled: !_busy && !library.scanning,
                                        itemBuilder: (_) => const [
                                              PopupMenuItem(
                                                  value: 'scan',
                                                  child: Text('Rescan source')),
                                              PopupMenuItem(
                                                  value: 'remove',
                                                  child: Text(
                                                      'Remove source from library'))
                                            ],
                                        onSelected: (action) => _run(() =>
                                            action == 'scan'
                                                ? library.rescan(
                                                    sourceId: source.id,
                                                    force: true)
                                                : library
                                                    .removeSource(source.id)))),
                              const Padding(
                                  padding: EdgeInsets.only(bottom: 12),
                                  child: Text(
                                      'Removing a source keeps unavailable entries in favorites and saved playlists. Music files are never deleted.')),
                            ]),
                        if (library.scanning || _busy)
                          const LinearProgressIndicator(),
                        const SizedBox(height: 12),
                        if (_group != null)
                          Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                  onPressed: () =>
                                      setState(() => _group = null),
                                  icon: const Icon(Icons.arrow_back),
                                  label: Text(
                                      'All ${_label(_view).toLowerCase()}'))),
                        Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                  _group?.replaceAll('\n', ' · ') ??
                                      list?.name ??
                                      library.smartLists
                                          .where((l) => l.id == _smart)
                                          .firstOrNull
                                          ?.name ??
                                      '${rows.length} tracks',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              SizedBox(
                                  width: 200,
                                  child: DropdownButton<LibrarySort>(
                                      isExpanded: true,
                                      value: _sort,
                                      items: [
                                        for (final sort in LibrarySort.values)
                                          DropdownMenuItem(
                                              value: sort,
                                              child: Text(_sortLabel(sort)))
                                      ],
                                      onChanged: _smart != null
                                          ? null
                                          : (v) {
                                              if (v != null) {
                                                setState(() => _sort = v);
                                              }
                                            })),
                              if (_smart != null)
                                PopupMenuButton<String>(
                                    tooltip: 'Smart list actions',
                                    onSelected: _smartAction,
                                    itemBuilder: (_) => const [
                                          PopupMenuItem(
                                              value: 'edit',
                                              child: Text('Edit smart list')),
                                          PopupMenuItem(
                                              value: 'delete',
                                              child: Text('Delete smart list'))
                                        ]),
                              if (list != null)
                                PopupMenuButton<String>(
                                    tooltip: 'Playlist actions',
                                    onSelected: _playlistAction,
                                    itemBuilder: (_) => [
                                          const PopupMenuItem(
                                              value: 'rename',
                                              child: Text('Rename playlist')),
                                          const PopupMenuItem(
                                              value: 'delete',
                                              child: Text(
                                                  'Delete saved playlist')),
                                          if (_selection.isNotEmpty)
                                            const PopupMenuItem(
                                                value: 'remove',
                                                child: Text(
                                                    'Remove selected tracks'))
                                        ]),
                              if (!grouped)
                                TextButton(
                                    onPressed: rows.isEmpty
                                        ? null
                                        : () => setState(() {
                                              _selection.clear();
                                              _selection.addAll(selectionKeys);
                                            }),
                                    child: const Text('Select shown')),
                              if (_selection.isNotEmpty)
                                TextButton(
                                    onPressed: () => setState(_selection.clear),
                                    child: const Text('Clear selection')),
                            ]),
                        if (_selection.isNotEmpty)
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            Text('${_selection.length} selected'),
                            for (final mode in SourceAddMode.values)
                              OutlinedButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _run(() =>
                                          widget.onQueue(_selectedIds(), mode)),
                                  child: Text(switch (mode) {
                                    SourceAddMode.replaceAndPlay =>
                                      'Replace queue and play',
                                    SourceAddMode.appendAndPlay =>
                                      'Append and play',
                                    SourceAddMode.appendKeepState =>
                                      'Append, keep playback',
                                    SourceAddMode.playNext =>
                                      'Play next (Shuffle off)'
                                  })),
                            TextButton(
                                onPressed: _busy ? null : _saveSelection,
                                child: const Text('Save as playlist')),
                            if (library.playlists.isNotEmpty)
                              TextButton(
                                  onPressed: _busy ? null : _addToPlaylist,
                                  child: const Text('Add to playlist')),
                          ]),
                        if (rows.isEmpty)
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 24),
                              child: Column(children: [
                                Text(library.hasSources
                                    ? 'No matching music. Check sources or rescan.'
                                    : 'Add a music source to build your library.'),
                                if (!library.hasSources)
                                  FilledButton.icon(
                                      onPressed: _busy
                                          ? null
                                          : () => _run(widget.onAddSource),
                                      icon: const Icon(Icons.folder_open),
                                      label: const Text('Add music source'))
                              ])),
                      ])),
                  if (grouped)
                    SliverList.builder(
                        itemCount: keys.length,
                        itemBuilder: (context, i) {
                          final key = keys[i], items = groups[key]!;
                          return ListTile(
                              leading: _art(items.first),
                              title: Text(key.replaceAll('\n', ' · ')),
                              subtitle: Text('${items.length} tracks'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => setState(() {
                                    _group = key;
                                    _selection.clear();
                                  }));
                        })
                  else
                    SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                          final t = rows[i], available = library.available(t);
                          return ListTile(
                              key: ValueKey('${t.id}:$i'),
                              leading: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Checkbox(
                                        value: _selection
                                            .contains(selectionKeys[i]),
                                        onChanged: _busy
                                            ? null
                                            : (value) => setState(() {
                                                  if (value == true) {
                                                    _selection
                                                        .add(selectionKeys[i]);
                                                  } else {
                                                    _selection.remove(
                                                        selectionKeys[i]);
                                                  }
                                                })),
                                    _art(t)
                                  ]),
                              title: Text(t.title,
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                  [
                                    if (t.artist.isNotEmpty) t.artist,
                                    if (t.album.isNotEmpty) t.album,
                                    if (t.genre.isNotEmpty) t.genre,
                                    if (t.year != null) '${t.year}',
                                    if (library.stats(t.id).rating > 0)
                                      '${library.stats(t.id).rating} ★',
                                    if (library.stats(t.id).playCount > 0)
                                      '${library.stats(t.id).playCount} plays',
                                    if (library.stats(t.id).skipCount > 0)
                                      '${library.stats(t.id).skipCount} skips',
                                    if (_view == LibraryView.duplicates)
                                      t.locator,
                                    if (!available)
                                      t.error ??
                                          'Unavailable — rescan or restore source access'
                                  ].join(' · '),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis),
                              onTap: _busy || !available
                                  ? null
                                  : () => _run(() => widget.onQueue(
                                      [t.id], SourceAddMode.replaceAndPlay)),
                              trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                        tooltip: library.isFavorite(t.id)
                                            ? 'Remove from favorites'
                                            : 'Add to favorites',
                                        onPressed: _busy
                                            ? null
                                            : () => _run(() =>
                                                library.toggleFavorite(t.id)),
                                        icon: Icon(library.isFavorite(t.id)
                                            ? Icons.favorite
                                            : Icons.favorite_border)),
                                    PopupMenuButton<String>(
                                        tooltip: 'Track collection actions',
                                        enabled: !_busy && !library.scanning,
                                        onSelected: (action) =>
                                            _trackAction(action, t),
                                        itemBuilder: (_) => [
                                              const PopupMenuItem(
                                                  value: 'rating',
                                                  child: Text('Rate track')),
                                              const PopupMenuItem(
                                                  value: 'history',
                                                  child: Text(
                                                      'Track listening history')),
                                              if (available)
                                                const PopupMenuItem(
                                                    value: 'tags',
                                                    child: Text(
                                                        'Edit file tags and cover')),
                                              if (!available)
                                                const PopupMenuItem(
                                                    value: 'relink',
                                                    child: Text(
                                                        'Relink unavailable track'))
                                            ])
                                  ]));
                        }),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ])));
      });
}
