// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:ui';

const double classicPanelWidth = 275;
const double classicPanelHeight = 116;
const double defaultPlaylistHeight = 232;
const double maximumPlaylistHeight = 8192;
const double maximumPlaylistWidth = 8192;

/// Keep the title and resize grip reachable on the player's monitor. Cascade
/// auxiliary panels so opening another one does not cover every title bar.
Rect initialAuxiliaryBounds(Rect main, Size requested, Rect work,
    {int cascade = 0, Size minimum = const Size(400, 220)}) {
  final width = requested.width.clamp(
      minimum.width, work.width < minimum.width ? minimum.width : work.width);
  final height = requested.height.clamp(minimum.height,
      work.height < minimum.height ? minimum.height : work.height);
  final rightSpace = work.right - main.right;
  final preferredX = rightSpace >= width ? main.right : main.left - width;
  final x = (preferredX + cascade * 28).clamp(work.left,
      work.right - width < work.left ? work.left : work.right - width);
  final y = (main.top + cascade * 28).clamp(work.top,
      work.bottom - height < work.top ? work.top : work.bottom - height);
  return Rect.fromLTWH(
      x.toDouble(), y.toDouble(), width.toDouble(), height.toDouble());
}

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

/// Resize from a fixed top-left in the caller's window/pointer coordinate space.
/// Peer dimensions match anywhere; edge alignment requires overlapping spans.
/// Compare against the raw requested size each time so leaving the snap band
/// releases it in either direction without accumulating a sticky snapped size.
Size snapResizeTarget(Rect initialBounds, Size requested, Iterable<Rect> others,
    {required Size minimum, required Size maximum, double distance = 12}) {
  assert(minimum.width.isFinite && minimum.height.isFinite);
  assert(maximum.width.isFinite && maximum.height.isFinite);
  assert(minimum.width >= 0 && minimum.height >= 0);
  assert(maximum.width >= minimum.width && maximum.height >= minimum.height);

  double rawAxis(double requested, double initial, double minimum) =>
      requested.isFinite
          ? requested
          : initial.isFinite && initial >= 0
              ? initial
              : minimum;

  final rawWidth = rawAxis(requested.width, initialBounds.width, minimum.width);
  final rawHeight =
      rawAxis(requested.height, initialBounds.height, minimum.height);
  var width = rawWidth.clamp(minimum.width, maximum.width).toDouble();
  var height = rawHeight.clamp(minimum.height, maximum.height).toDouble();
  if (!distance.isFinite || distance < 0) return Size(width, height);

  var bestWidthDistance = double.infinity;
  var bestHeightDistance = double.infinity;
  var bestWidthPriority = 2;
  var bestHeightPriority = 2;

  void considerWidth(double candidate, int priority) {
    if (!candidate.isFinite ||
        candidate < minimum.width ||
        candidate > maximum.width) {
      return;
    }
    final delta = (candidate - rawWidth).abs();
    if (delta <= distance &&
        (delta < bestWidthDistance ||
            (delta == bestWidthDistance &&
                (priority < bestWidthPriority ||
                    (priority == bestWidthPriority && candidate < width))))) {
      width = candidate;
      bestWidthDistance = delta;
      bestWidthPriority = priority;
    }
  }

  void considerHeight(double candidate, int priority) {
    if (!candidate.isFinite ||
        candidate < minimum.height ||
        candidate > maximum.height) {
      return;
    }
    final delta = (candidate - rawHeight).abs();
    if (delta <= distance &&
        (delta < bestHeightDistance ||
            (delta == bestHeightDistance &&
                (priority < bestHeightPriority ||
                    (priority == bestHeightPriority && candidate < height))))) {
      height = candidate;
      bestHeightDistance = delta;
      bestHeightPriority = priority;
    }
  }

  // Use the constrained raw spans, never a dimension already changed by a snap.
  final rawRight = initialBounds.left +
      rawWidth.clamp(minimum.width, maximum.width).toDouble();
  final rawBottom = initialBounds.top +
      rawHeight.clamp(minimum.height, maximum.height).toDouble();
  for (final other in others) {
    if (!other.left.isFinite ||
        !other.top.isFinite ||
        !other.right.isFinite ||
        !other.bottom.isFinite ||
        !other.width.isFinite ||
        !other.height.isFinite ||
        other.width < 0 ||
        other.height < 0) {
      continue;
    }
    considerWidth(other.width, 0);
    considerHeight(other.height, 0);
    if (initialBounds.top < other.bottom && rawBottom > other.top) {
      considerWidth(other.left - initialBounds.left, 1);
      considerWidth(other.right - initialBounds.left, 1);
    }
    if (initialBounds.left < other.right && rawRight > other.left) {
      considerHeight(other.top - initialBounds.top, 1);
      considerHeight(other.bottom - initialBounds.top, 1);
    }
  }
  return Size(width.clamp(minimum.width, maximum.width).toDouble(),
      height.clamp(minimum.height, maximum.height).toDouble());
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

/// Classic panels form the right column; visualization and tools sit beside it.
/// This keeps a normal six-panel group connected without a tall vertical stack.
Map<String, Rect> attachedPanelBounds(
    Rect main, Map<String, Size> sizes, Rect work) {
  final result = <String, Rect>{'main': main};
  var y = main.bottom;
  for (final kind in ['equalizer', 'playlist']) {
    final size = sizes[kind];
    if (size == null) continue;
    result[kind] = Rect.fromLTWH(main.left, y, size.width, size.height);
    y += size.height;
  }
  var left = main.left;
  final visualization = sizes['visualization'];
  if (visualization != null) {
    left -= visualization.width;
    result['visualization'] = Rect.fromLTWH(
        left, main.top, visualization.width, visualization.height);
  }
  final tools =
      ['visualizationSettings', 'systemLogs'].where(sizes.containsKey).toList();
  if (tools.isNotEmpty) {
    y = main.top;
    for (final kind in tools) {
      final size = sizes[kind]!;
      result[kind] =
          Rect.fromLTWH(left - size.width, y, size.width, size.height);
      y += size.height;
    }
  }
  var group = main;
  for (final bounds in result.values) {
    group = group.expandToInclude(bounds);
  }
  final x = group.width <= work.width
      ? group.left.clamp(work.left, work.right - group.width)
      : work.right - group.width;
  final top = group.height <= work.height
      ? group.top.clamp(work.top, work.bottom - group.height)
      : work.top;
  var offset = Offset(x - group.left, top - group.top);
  final shiftedMain = main.shift(offset);
  final mainX = shiftedMain.left.clamp(
      work.left,
      work.right - main.width < work.left
          ? work.left
          : work.right - main.width);
  final mainY = shiftedMain.top.clamp(
      work.top,
      work.bottom - main.height < work.top
          ? work.top
          : work.bottom - main.height);
  offset += Offset(mainX - shiftedMain.left, mainY - shiftedMain.top);
  return result.map((kind, bounds) => MapEntry(kind, bounds.shift(offset)));
}
