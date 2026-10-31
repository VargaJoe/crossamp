import 'package:flutter/material.dart';
import '../services/player_controller.dart';
import '../services/player_session.dart';

class QueueToolsPage extends StatefulWidget {
  const QueueToolsPage({super.key, required this.session});
  final PlayerSession session;
  @override
  State<QueueToolsPage> createState() => _QueueToolsPageState();
}

class _QueueToolsPageState extends State<QueueToolsPage> {
  String _query = '';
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
        return Scaffold(
            appBar: AppBar(title: const Text('Queue · search and jump')),
            body: Column(children: [
              Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                          labelText:
                              'Search title, artist, album, path or queue number',
                          prefixIcon: Icon(Icons.search)),
                      onChanged: (text) => setState(() => _query = text))),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [
                    Expanded(
                        child:
                            Text('${found.length} of ${tracks.length} tracks')),
                    TextButton.icon(
                        onPressed: () => s.command('files',
                            {'addMode': SourceAddMode.appendKeepState.name}),
                        icon: const Icon(Icons.add),
                        label: const Text('Append files')),
                  ])),
              const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                      'Tap a track to play it now. Play next moves that occurrence after the current track and switches Shuffle off.')),
              Expanded(
                  child: ListView.builder(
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
                                track.album.isEmpty
                                    ? track.locator
                                    : track.album,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            onTap: () =>
                                s.command('jumpTo', {'path': track.path}),
                            trailing: PopupMenuButton<String>(
                                tooltip: 'Track actions',
                                onSelected: (op) => s.command(
                                    op, {'path': track.path, 'index': index}),
                                itemBuilder: (_) => [
                                      const PopupMenuItem(
                                          value: 'jumpTo',
                                          child: Text('Play now')),
                                      if (index != s.currentIndex)
                                        const PopupMenuItem(
                                            value: 'moveNext',
                                  child: Text('Play next (Shuffle off)'))
                                    ]));
                      })),
            ]));
      });
}
