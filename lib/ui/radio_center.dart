// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/material.dart';
import '../services/player_controller.dart';
import '../services/player_session.dart';
import '../services/radio_catalog.dart';
import 'feature_chrome.dart';

String radioAddModeLabel(SourceAddMode mode) => switch (mode) {
      SourceAddMode.replaceAndPlay => 'Replace queue and play',
      SourceAddMode.appendAndPlay => 'Append and play',
      SourceAddMode.appendKeepState => 'Append, keep playback',
      SourceAddMode.playNext => 'Play next (Shuffle off)',
    };

/// The same route is used by the desktop main owner and the Android player.
class RadioCenterPage extends StatefulWidget {
  const RadioCenterPage(
      {super.key,
      required this.library,
      this.player,
      this.session,
      required this.onAdd,
      this.catalog})
      : assert(player != null || session != null);
  final RadioLibrary library;
  final PlayerController? player;
  final PlayerSession? session;
  final Future<void> Function(RadioStation, SourceAddMode) onAdd;
  final RadioCatalog? catalog;
  @override
  State<RadioCenterPage> createState() => _RadioCenterPageState();
}

class _RadioCenterPageState extends State<RadioCenterPage> {
  String? get _playerError =>
      widget.player?.error ?? widget.session?.data['error'] as String?;
  String? get _connection =>
      widget.player?.radioConnectionState ??
      widget.session?.data['radioConnectionState'] as String?;
  String? get _streamTitle =>
      widget.player?.playback.streamTitle ??
      widget.session?.playback.streamTitle;
  late final RadioCatalog _catalog = widget.catalog ?? RadioCatalog();
  final _name = TextEditingController();
  final _country = TextEditingController();
  final _language = TextEditingController();
  final _tag = TextEditingController();
  final _manualName = TextEditingController();
  final _url = TextEditingController();
  final _logo = TextEditingController();
  List<RadioStation> _results = [];
  bool _busy = false, _filters = false;
  int _ticket = 0, _tab = 0;
  String? _error;
  SourceAddMode _manualMode = SourceAddMode.appendAndPlay;

  @override
  void initState() {
    super.initState();
    widget.session?.addListener(_visibilityChanged);
  }

  void _visibilityChanged() {
    if (widget.session?.panelVisible('radioCenter') != false || !_busy) return;
    _ticket++;
    _catalog.cancel();
    if (mounted) setState(() => _busy = false);
  }

  @override
  void dispose() {
    widget.session?.removeListener(_visibilityChanged);
    _ticket++;
    _catalog.cancel();
    if (widget.catalog == null) _catalog.dispose();
    for (final control in [
      _name,
      _country,
      _language,
      _tag,
      _manualName,
      _url,
      _logo
    ]) {
      control.dispose();
    }
    super.dispose();
  }

  Future<void> _search() async {
    final ticket = ++_ticket;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final found = await _catalog.search(RadioSearch(
          name: _name.text.trim(),
          country: _country.text.trim(),
          language: _language.text.trim(),
          tag: _tag.text.trim()));
      if (mounted && ticket == _ticket) setState(() => _results = found);
    } on RadioSearchCancelled {
      // Closing, cancelling or replacing this query is an ordinary action.
    } catch (e) {
      if (mounted && ticket == _ticket) setState(() => _error = '$e');
    } finally {
      if (mounted && ticket == _ticket) setState(() => _busy = false);
    }
  }

  Future<void> _add(RadioStation station, SourceAddMode mode) async {
    try {
      await widget.onAdd(station, mode);
      if (!mounted) return;
      setState(() => _error = _playerError);
      if (_error == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Added ${station.name}')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _manual() async {
    try {
      final source = MediaSource.remote(_url.text);
      final name = _manualName.text.trim();
      if (name.isEmpty || name.length > 200) {
        throw const FormatException(
            'Enter a station name (up to 200 characters).');
      }
      final logo = _logo.text.trim();
      if (logo.isNotEmpty) MediaSource.remote(logo);
      final station = RadioStation.manual(name: name, url: source.locator)
          .copyWith(favicon: logo);
      await widget.library.saveManual(station);
      await _add(station, _manualMode);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _libraryAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Widget _field(TextEditingController controller, String label) => TextField(
      controller: controller,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _search(),
      decoration: InputDecoration(labelText: label, isDense: true));

  Widget _station(RadioStation station, {bool manual = false}) {
    final details = [station.country, station.language, station.tags.join(', ')]
        .where((value) => value.isNotEmpty)
        .join(' · ');
    const fallback = Icon(Icons.radio);
    return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: SizedBox(
            width: 36,
            height: 36,
            child: station.favicon.isEmpty
                ? fallback
                : Image.network(station.favicon,
                    fit: BoxFit.contain,
                    cacheWidth: 72,
                    cacheHeight: 72,
                    errorBuilder: (_, __, ___) => fallback)),
        title: Text(station.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: details.isEmpty
            ? null
            : Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
              tooltip: widget.library.isFavorite(station.id)
                  ? 'Remove favorite'
                  : 'Add favorite',
              onPressed: () =>
                  _libraryAction(() => widget.library.toggleFavorite(station)),
              icon: Icon(widget.library.isFavorite(station.id)
                  ? Icons.star
                  : Icons.star_border)),
          PopupMenuButton<String>(
              tooltip: 'Add station to queue',
              icon: const Icon(Icons.playlist_add),
              onSelected: (value) {
                if (value == 'remove') {
                  _libraryAction(() => widget.library.removeManual(station.id));
                } else {
                  _add(station, SourceAddMode.values.byName(value));
                }
              },
              itemBuilder: (_) => [
                    for (final mode in SourceAddMode.values)
                      PopupMenuItem(
                          value: mode.name,
                          child: Text(radioAddModeLabel(mode))),
                    if (manual)
                      const PopupMenuItem(
                          value: 'remove', child: Text('Remove saved station')),
                  ]),
        ]));
  }

  Widget _list(List<RadioStation> stations, String empty,
          {bool manual = false}) =>
      stations.isEmpty
          ? SliverToBoxAdapter(
              child: Center(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(empty, textAlign: TextAlign.center))))
          : SliverList.builder(
              itemCount: stations.length,
              itemBuilder: (_, index) =>
                  _station(stations[index], manual: manual));

  List<Widget> _searchBody() => [
        SliverToBoxAdapter(
            child: Column(children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(children: [
                Row(children: [
                  Expanded(child: _field(_name, 'Station name')),
                  IconButton(
                      tooltip: 'Country, language and genre filters',
                      onPressed: () => setState(() => _filters = !_filters),
                      icon: Icon(_filters
                          ? Icons.filter_alt
                          : Icons.filter_alt_outlined)),
                  IconButton(
                      tooltip: _busy ? 'Cancel search' : 'Search stations',
                      onPressed: _busy
                          ? () {
                              _ticket++;
                              _catalog.cancel();
                              setState(() => _busy = false);
                            }
                          : _search,
                      icon: Icon(_busy ? Icons.close : Icons.search)),
                ]),
                if (_filters)
                  Row(children: [
                    Expanded(child: _field(_country, 'Country')),
                    const SizedBox(width: 8),
                    Expanded(child: _field(_language, 'Language')),
                    const SizedBox(width: 8),
                    Expanded(child: _field(_tag, 'Genre / tag')),
                  ]),
              ])),
          if (_busy) const LinearProgressIndicator(),
        ])),
        _list(_results,
            'Search the open Radio Browser catalog.\nNo account required.'),
        const SliverToBoxAdapter(
            child: Padding(
                padding: EdgeInsets.all(4),
                child: Text('Catalog: radio-browser.info',
                    style: TextStyle(fontSize: 11)))),
      ];

  Widget _manualBody() => SliverToBoxAdapter(
      child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            TextField(
                controller: _manualName,
                decoration: const InputDecoration(labelText: 'Station name')),
            TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                    labelText: 'Stream URL (HTTP / HTTPS / ICY)')),
            TextField(
                controller: _logo,
                keyboardType: TextInputType.url,
                decoration:
                    const InputDecoration(labelText: 'Logo URL (optional)')),
            DropdownButton<SourceAddMode>(
                isExpanded: true,
                value: _manualMode,
                items: [
                  for (final mode in SourceAddMode.values)
                    DropdownMenuItem(
                        value: mode, child: Text(radioAddModeLabel(mode)))
                ],
                onChanged: (mode) {
                  if (mode != null) setState(() => _manualMode = mode);
                }),
            FilledButton(
                onPressed: _manual, child: const Text('Save and add station')),
            for (final station in widget.library.manualStations)
              _station(station, manual: true),
          ])));

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation:
          Listenable.merge([widget.library, widget.player ?? widget.session]),
      builder: (context, _) => CrossAmpPage(
          title: 'Radio center',
          leading: Navigator.canPop(context)
              ? IconButton(
                  tooltip: 'Back to player',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.pop(context))
              : null,
          body: SafeArea(
              child: CustomScrollView(slivers: [
            SliverToBoxAdapter(
                child: Column(children: [
              if (_connection != null)
                Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(children: [
                      Expanded(
                          child: Text(
                              [
                                _connection!,
                                if (_streamTitle?.isNotEmpty == true)
                                  _streamTitle!,
                              ].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis)),
                      IconButton(
                          tooltip: 'Stop radio and cancel reconnect',
                          onPressed: widget.player?.stop ??
                              () => widget.session!.command('stop'),
                          icon: const Icon(Icons.stop)),
                    ])),
              if (_error != null || widget.library.storageError != null)
                Row(children: [
                  Expanded(
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(_error ?? widget.library.storageError!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color:
                                      Theme.of(context).colorScheme.error)))),
                  if (_error != null)
                    IconButton(
                        tooltip: 'Dismiss error',
                        onPressed: () => setState(() => _error = null),
                        icon: const Icon(Icons.close))
                ]),
              Row(children: [
                for (final (index, label)
                    in ['Search', 'Favorites', 'History', 'Manual'].indexed)
                  Expanded(
                      child: TextButton(
                          onPressed: () => setState(() => _tab = index),
                          style: TextButton.styleFrom(
                              backgroundColor: _tab == index
                                  ? Theme.of(context)
                                      .colorScheme
                                      .primaryContainer
                                  : null),
                          child: Text(label))),
              ]),
            ])),
            ...switch (_tab) {
              0 => _searchBody(),
              1 => [
                  _list(widget.library.favorites,
                      'Star a station to keep it here.')
                ],
              2 => [
                  _list(widget.library.history,
                      'Stations appear after playback starts.')
                ],
              _ => [_manualBody()],
            },
          ]))));
}
