import 'dart:ui';
import 'package:cross_amp/services/window_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'Attach keeps main reachable when the playlist is wider than the monitor',
      () {
    const work = Rect.fromLTWH(0, 0, 1280, 720);
    final bounds = attachedPanelBounds(
        const Rect.fromLTWH(100, 100, 275, 116),
        {
          'playlist': const Size(2000, 232),
          'visualization': const Size(800, 600),
        },
        work);
    expect(bounds['main']!.left >= work.left, isTrue);
    expect(bounds['main']!.right <= work.right, isTrue);
    expect(connectedPanels(bounds, 'main'), bounds.keys.toSet());
  });
  test('oversized Attach group keeps the main player on a small monitor', () {
    const work = Rect.fromLTWH(0, 0, 1280, 720);
    final bounds = attachedPanelBounds(
        const Rect.fromLTWH(100, 100, 275, 116),
        {
          'visualization': const Size(800, 600),
          'visualizationSettings': const Size(550, 460),
          'systemLogs': const Size(550, 460),
        },
        work);
    expect(bounds['main']!.left >= work.left, isTrue);
    expect(bounds['main']!.right <= work.right, isTrue);
    expect(bounds['main']!.bottom <= work.bottom, isTrue);
    expect(connectedPanels(bounds, 'main'), bounds.keys.toSet());
  });
  test('six-panel Attach fits a normal monitor and forms one connected group',
      () {
    const work = Rect.fromLTWH(0, 0, 1920, 1040);
    final bounds = attachedPanelBounds(
        const Rect.fromLTWH(100, 100, 275, 116),
        {
          'equalizer': const Size(275, 116),
          'playlist': const Size(275, 232),
          'visualization': const Size(800, 600),
          'visualizationSettings': const Size(550, 460),
          'systemLogs': const Size(550, 460),
        },
        work);
    expect(connectedPanels(bounds, 'main'), bounds.keys.toSet());
    for (final rect in bounds.values) {
      expect(
          rect.left >= work.left &&
              rect.top >= work.top &&
              rect.right <= work.right &&
              rect.bottom <= work.bottom,
          isTrue);
    }
  });
  test('auxiliary placement keeps all controls on a small work area', () {
    const work = Rect.fromLTWH(0, 0, 1366, 728);
    final bounds = initialAuxiliaryBounds(
        const Rect.fromLTWH(545, 326, 275, 116), const Size(800, 600), work);
    expect(work.contains(bounds.topLeft), isTrue);
    expect(bounds.right <= work.right && bounds.bottom <= work.bottom, isTrue);
    expect(bounds.size, const Size(800, 600));
  });
  test(
      'auxiliary placement uses negative monitor origins and limits large sizes',
      () {
    const work = Rect.fromLTWH(-1920, 0, 1920, 1040);
    final bounds = initialAuxiliaryBounds(
        const Rect.fromLTWH(-1800, 50, 275, 116), const Size(4096, 2160), work);
    expect(bounds, work);
  });
  test('playlist height normalization keeps a safe logical size', () {
    expect(normalizePlaylistHeight(null), defaultPlaylistHeight);
    expect(normalizePlaylistHeight('348'), defaultPlaylistHeight);
    expect(normalizePlaylistHeight(double.nan), defaultPlaylistHeight);
    expect(normalizePlaylistHeight(double.infinity), defaultPlaylistHeight);
    expect(normalizePlaylistHeight(50), classicPanelHeight);
    expect(normalizePlaylistHeight(347.6), 348);
    expect(normalizePlaylistHeight(maximumPlaylistHeight + 1),
        maximumPlaylistHeight);
  });

  test('nearby panels snap but distant panels stay independent', () {
    const main = Rect.fromLTWH(100, 100, 275, 116);
    expect(snapPanel(const Rect.fromLTWH(104, 222, 275, 116), [main]),
        const Rect.fromLTWH(100, 216, 275, 116));
    const far = Rect.fromLTWH(800, 650, 275, 116);
    expect(snapPanel(far, [main]), far);
  });
  test('docked graph includes a chain and excludes detached panels', () {
    final panels = {
      'main': const Rect.fromLTWH(0, 0, 275, 116),
      'equalizer': const Rect.fromLTWH(0, 116, 275, 116),
      'playlist': const Rect.fromLTWH(0, 232, 275, 232),
      'detached': const Rect.fromLTWH(500, 100, 275, 116)
    };
    expect(connectedPanels(panels, 'main'), {'main', 'equalizer', 'playlist'});
  });
  test('corner-only contact does not drag an unrelated panel', () {
    expect(
        panelsTouch(const Rect.fromLTWH(0, 0, 275, 116),
            const Rect.fromLTWH(275, 116, 275, 116)),
        false);
  });
}
