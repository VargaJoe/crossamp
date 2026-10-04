import 'dart:ui';

const double classicPanelWidth = 275;
const double classicPanelHeight = 116;
const double defaultPlaylistHeight = 232;
const double maximumPlaylistHeight = 8192;
const double maximumPlaylistWidth = 8192;

double normalizePlaylistWidth(Object? value) {
  if (value is! num || !value.toDouble().isFinite) return classicPanelWidth;
  return value
      .toDouble()
      .clamp(classicPanelWidth, maximumPlaylistWidth)
      .roundToDouble();
}

/// Playlist height is persisted in logical pixels so 1x/2x skin scaling can
/// change without changing the user's chosen number of visible rows.
double normalizePlaylistHeight(Object? value) {
  if (value is! num) return defaultPlaylistHeight;
  final height = value.toDouble();
  if (!height.isFinite) return defaultPlaylistHeight;
  return height
      .clamp(classicPanelHeight, maximumPlaylistHeight)
      .roundToDouble();
}

/// Flutter view pointer deltas and native window sizes use logical pixels.
/// Skin scale changes the persisted size, not the pointer displacement.
Size playlistResizeTarget(
    Size initialWindowSize, Offset origin, Offset pointer, double skinScale) {
  final delta = pointer - origin;
  return Size(
        normalizePlaylistWidth(
            (initialWindowSize.width + delta.dx) / skinScale),
        normalizePlaylistHeight(
            (initialWindowSize.height + delta.dy) / skinScale),
      ) *
      skinScale;
}

/// Snap only nearby edges with overlapping spans; keep unrelated windows free.
Rect snapPanel(Rect moving, Iterable<Rect> others, {double distance = 12}) {
  var x = moving.left, y = moving.top;
  var bestX = distance + 1, bestY = distance + 1;
  for (final other in others) {
    if (moving.bottom >= other.top - distance &&
        moving.top <= other.bottom + distance) {
      for (final candidate in [
        other.right,
        other.left - moving.width,
        other.left,
        other.right - moving.width
      ]) {
        final delta = (candidate - moving.left).abs();
        if (delta <= distance && delta < bestX) {
          x = candidate;
          bestX = delta;
        }
      }
    }
    if (moving.right >= other.left - distance &&
        moving.left <= other.right + distance) {
      for (final candidate in [
        other.bottom,
        other.top - moving.height,
        other.top,
        other.bottom - moving.height
      ]) {
        final delta = (candidate - moving.top).abs();
        if (delta <= distance && delta < bestY) {
          y = candidate;
          bestY = delta;
        }
      }
    }
  }
  return Rect.fromLTWH(x, y, moving.width, moving.height);
}

bool panelsTouch(Rect a, Rect b) {
  final horizontal =
      (a.right - b.left).abs() < 2 || (b.right - a.left).abs() < 2;
  final vertical = (a.bottom - b.top).abs() < 2 || (b.bottom - a.top).abs() < 2;
  return (horizontal && a.top < b.bottom && a.bottom > b.top) ||
      (vertical && a.left < b.right && a.right > b.left);
}

Set<String> connectedPanels(Map<String, Rect> frames, String root) {
  final connected = <String>{root};
  var changed = true;
  while (changed) {
    changed = false;
    for (final entry in frames.entries) {
      if (connected.contains(entry.key)) continue;
      if (connected.any((key) => panelsTouch(frames[key]!, entry.value))) {
        connected.add(entry.key);
        changed = true;
      }
    }
  }
  return connected;
}
