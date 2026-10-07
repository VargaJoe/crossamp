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

  group('resize snapping', () {
    const minimum = Size(100, 80);
    const maximum = Size(1000, 800);
    const initial = Rect.fromLTWH(100, 100, 400, 300);

    Size resize(Size requested, Iterable<Rect> peers,
            {Rect bounds = initial, double distance = 12}) =>
        snapResizeTarget(bounds, requested, peers,
            minimum: minimum, maximum: maximum, distance: distance);

    test('matches peer dimensions despite different positions', () {
      expect(
          resize(const Size(281, 237),
              [const Rect.fromLTWH(-900, 1400, 275, 232)]),
          const Size(275, 232));
    });

    test('width and height choose their nearest targets independently', () {
      expect(
          resize(const Size(279, 235), [
            const Rect.fromLTWH(-900, 1400, 275, 500),
            const Rect.fromLTWH(1800, -1200, 600, 232),
          ]),
          const Size(275, 232));
    });

    test('aligns the moving right and bottom to overlapping peer edges', () {
      expect(
          resize(const Size(395, 297), [
            const Rect.fromLTWH(500, 150, 250, 500),
            const Rect.fromLTWH(150, 400, 600, 200),
          ]),
          const Size(400, 300));
      expect(
          resize(const Size(645, 497), [
            const Rect.fromLTWH(500, 150, 250, 500),
            const Rect.fromLTWH(150, 400, 600, 200),
          ]),
          const Size(650, 500));
    });

    test('size snap releases above and below the raw pointer tolerance', () {
      const peers = [Rect.fromLTWH(-900, 1400, 275, 232)];
      for (final delta in [-12.0, 0.0, 12.0]) {
        expect(resize(Size(275 + delta, 232 + delta), peers),
            const Size(275, 232));
      }
      for (final delta in [-13.0, 13.0]) {
        final requested = Size(275 + delta, 232 + delta);
        expect(resize(requested, peers), requested);
      }
    });

    test('edge snap releases in both directions with the same initial bounds',
        () {
      const peers = [Rect.fromLTWH(500, 100, 200, 600)];
      expect(resize(const Size(389, 300), peers), const Size(400, 300));
      expect(resize(const Size(411, 300), peers), const Size(400, 300));
      expect(resize(const Size(387, 300), peers), const Size(387, 300));
      expect(resize(const Size(413, 300), peers), const Size(413, 300));
    });

    test('clamps requests and rejects snap candidates outside constraints', () {
      expect(resize(const Size(-20, 1200), []), const Size(100, 800));
      expect(
          resize(const Size(105, 795), [
            const Rect.fromLTWH(-900, 1400, 95, 805),
            const Rect.fromLTWH(195, 150, 40, 700),
          ]),
          const Size(105, 795));
      // A raw request outside the range cannot magnetize a clamped boundary.
      expect(
          resize(const Size(1015, 815),
              [const Rect.fromLTWH(-900, 1400, 995, 795)]),
          const Size(1000, 800));
    });

    test('leaves untargeted axes and unrelated distant edges unchanged', () {
      const requested = Size(397, 297);
      expect(resize(requested, []), requested);
      expect(resize(requested, [const Rect.fromLTWH(500, 1200, 600, 500)]),
          requested);
      expect(resize(requested, [const Rect.fromLTWH(1200, 400, 600, 500)]),
          requested);
    });

    test('invalid peers and invalid tolerance cannot produce invalid sizes',
        () {
      const requested = Size(278, 234);
      expect(
          resize(requested, [
            const Rect.fromLTWH(0, 0, -275, 232),
            const Rect.fromLTWH(double.nan, 0, 275, 232),
            const Rect.fromLTWH(0, double.infinity, 275, 232),
          ]),
          requested);
      expect(resize(requested, [], distance: -1), requested);
      expect(resize(const Size(double.nan, double.infinity), []), initial.size);
    });

    test('equal-distance peer size wins over an edge independent of peer order',
        () {
      const dimension = Rect.fromLTWH(-900, 1400, 290, 290);
      const rightEdge = Rect.fromLTWH(410, 150, 500, 160);
      const bottomEdge = Rect.fromLTWH(150, 410, 160, 500);
      expect(resize(const Size(300, 300), [rightEdge, bottomEdge, dimension]),
          const Size(290, 290));
      expect(resize(const Size(300, 300), [dimension, bottomEdge, rightEdge]),
          const Size(290, 290));
      const higher = Rect.fromLTWH(-900, 1400, 310, 310);
      expect(resize(const Size(300, 300), [higher, dimension]),
          const Size(290, 290));
      expect(resize(const Size(300, 300), [dimension, higher]),
          const Size(290, 290));
    });

    test('uses 1x and 2x raw window sizes without multiplying pointer input',
        () {
      expect(
          resize(const Size(279, 235),
              [const Rect.fromLTWH(-900, 1400, 275, 232)]),
          const Size(275, 232));
      expect(
          resize(const Size(558, 470),
              [const Rect.fromLTWH(-1800, 2800, 550, 464)],
              bounds: const Rect.fromLTWH(200, 200, 800, 600)),
          const Size(550, 464));
      expect(
          resize(const Size(563, 477),
              [const Rect.fromLTWH(-1800, 2800, 550, 464)],
              bounds: const Rect.fromLTWH(200, 200, 800, 600)),
          const Size(563, 477));
    });
  });
}
