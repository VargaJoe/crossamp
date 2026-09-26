import 'dart:ui';
import 'package:cross_amp/services/window_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
