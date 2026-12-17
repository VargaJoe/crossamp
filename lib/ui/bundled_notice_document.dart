// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

/// Large licence aggregates keep one string; the view lays out visible chunks.
class BundledNoticeDocument {
  BundledNoticeDocument(this.text) {
    var start = 0;
    while (start < text.length) {
      var end = start + 6000;
      if (end > text.length) end = text.length;
      if (end < text.length) {
        final newline = text.lastIndexOf('\n', end);
        if (newline > start) {
          end = newline + 1;
        } else if (text.codeUnitAt(end - 1) >= 0xd800 &&
            text.codeUnitAt(end - 1) <= 0xdbff) {
          end--;
        }
      }
      _chunks.add((start, end));
      start = end;
    }
  }

  final String text;
  final _chunks = <(int, int)>[];
  int get chunkCount => _chunks.length;
  String chunk(int index) {
    final (start, end) = _chunks[index];
    return text.substring(start, end);
  }
}
