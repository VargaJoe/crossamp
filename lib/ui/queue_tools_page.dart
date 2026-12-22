// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'package:flutter/material.dart';
import '../services/player_controller.dart';
import '../services/player_session.dart';
import 'feature_chrome.dart';
import 'track_count.dart';

class QueueToolsPage extends StatefulWidget {
  const QueueToolsPage({super.key, required this.session});
  final PlayerSession session;
  @override
  State<QueueToolsPage> createState() => _QueueToolsPageState();
}

class _QueueToolsPageState extends State<QueueToolsPage> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: widget.session,
      builder: (context, _) {
        final s = widget.session;
        final tracks = s.tracks;
        final queueNumber = int.tryParse(_query.trim());
        final words = _query
            .toLowerCase()
            .trim()
            .split(RegExp(r'\s+'))
            .where((s) => s.isNotEmpty);
        final found = [
          for (var i = 0; i < tracks.length; i++)
            if (queueNumber != null
                ? i + 1 == queueNumber
                : words.every(
                    ('${tracks[i].displayTitle} ${tracks[i].album} ${tracks[i].locator}')
                        .toLowerCase()
                        .contains))
              i
        ];
        return CrossAmpPage(
            title: 'Queue · search and jump',
            body: CustomScrollView(slivers: [
              SliverPadding(
                  padding: const EdgeInsets.all(12),
                  sliver: SliverList.list(children: [
                    TextField(
                        controller: _search,
                        autofocus: true,
                        decoration: const InputDecoration(
                            labelText:
                                'Search title, artist, album, path or queue number',
                            prefixIcon: Icon(Icons.search)),
                        onChanged: (text) => setState(() => _query = text)),
                    const SizedBox(height: 8),
                    Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                              '${found.length} of ${trackCountLabel(tracks.length)}'),
                          TextButton.icon(
                              onPressed: () => s.command('files', {
                                    'addMode':
                                        SourceAddMode.appendKeepState.name
                                  }),
                              icon: const Icon(Icons.add),
                              label: const Text('Append files')),
                        ]),
                    const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: Text(
                            'Tap a track to play it now. Play next moves that occurrence after the current track and switches Shuffle off.')),
                  ])),
              SliverList.builder(
                  itemCount: found.length,
                  itemBuilder: (context, row) {
                    final index = found[row], track = tracks[found[row]];
                    return ListTile(
                        key: ValueKey(track.path),
                        selected: index == s.currentIndex,
                        leading: index == s.currentIndex
                            ? const Icon(Icons.play_arrow)
                            : Text('${index + 1}'),
                        title: Text(track.displayTitle),
                        subtitle: Text(
                            track.album.isEmpty ? track.locator : track.album,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        onTap: () => s.command('jumpTo', {'path': track.path}),
                        trailing: PopupMenuButton<String>(
                            tooltip: 'Track actions',
                            onSelected: (op) => s.command(
                                op, {'path': track.path, 'index': index}),
                            itemBuilder: (_) => [
                                  const PopupMenuItem(
                                      value: 'jumpTo', child: Text('Play now')),
                                  if (index != s.currentIndex)
                                    const PopupMenuItem(
                                        value: 'moveNext',
                                        child: Text('Play next (Shuffle off)'))
                                ]));
                  }),
            ]));
      });
}
