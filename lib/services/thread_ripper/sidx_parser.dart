import 'dart:typed_data';

/// Parses an HTTP-style inclusive byte range string such as `"992-2155"`.
(int, int)? parseByteRange(String? value) {
  if (value == null || value.isEmpty) return null;
  final match = RegExp(r'^(\d+)-(\d+)$').firstMatch(value.trim());
  if (match == null) return null;
  final start = int.tryParse(match[1]!);
  final end = int.tryParse(match[2]!);
  if (start == null || end == null || end < start) return null;
  return (start, end);
}

/// Scans top-level ISO BMFF boxes in [bytes] (assumed to start at file offset
/// 0) and returns the inclusive byte range of the first complete `sidx` box.
(int, int)? findSidxRange(Uint8List bytes) {
  if (bytes.length < 8) return null;
  final view = ByteData.sublistView(bytes);
  var offset = 0;
  while (offset + 8 <= bytes.length) {
    final size32 = view.getUint32(offset);
    final type = view.getUint32(offset + 4);
    int boxSize;
    int headerSize = 8;
    if (size32 == 1) {
      if (offset + 16 > bytes.length) return null;
      boxSize = view.getUint64(offset + 8);
      headerSize = 16;
    } else if (size32 == 0) {
      // Extends to EOF; we cannot confirm its full length from a prefix.
      return null;
    } else {
      boxSize = size32;
    }
    if (boxSize < headerSize) return null;
    final boxEnd = offset + boxSize - 1;
    if (type == _sidxType) {
      if (boxEnd >= bytes.length) return null;
      return (offset, boxEnd);
    }
    if (boxEnd >= bytes.length) return null;
    offset += boxSize;
  }
  return null;
}

const _sidxType = 0x73696478; // 'sidx'

/// A single entry in a flat ISO BMFF Segment Index (`sidx`) box.
class SidxEntry {
  const SidxEntry({
    required this.startMs,
    required this.endMs,
    required this.byteStart,
    required this.byteEnd,
  });

  final double startMs;
  final double endMs;
  final int byteStart;
  final int byteEnd;
}

/// Parsed flat ISO BMFF `sidx` box used to map seek timestamps to byte offsets.
class SegmentIndex {
  SegmentIndex._(this.entries);

  final List<SidxEntry> entries;

  /// Parses a single complete `sidx` box whose first byte sits at [sidxStart]
  /// in the media resource. Returns `null` for malformed, empty, or
  /// hierarchical (`reference_type == 1`) boxes.
  static SegmentIndex? parse(Uint8List box, int sidxStart) {
    if (box.length < 28 || sidxStart < 0) return null;
    final view = ByteData.sublistView(box);
    final size32 = view.getUint32(0);
    final type = view.getUint32(4);
    if (type != _sidxType) return null;

    int headerSize = 8;
    int boxSize = size32;
    if (size32 == 1) {
      if (box.length < 36) return null;
      boxSize = view.getUint64(8);
      headerSize = 16;
    }
    if (boxSize < headerSize || boxSize > box.length) return null;

    var cursor = headerSize;
    if (cursor + 12 > boxSize) return null;
    final version = view.getUint8(cursor);
    if (version != 0 && version != 1) return null;
    cursor += 4; // version (1) + flags (3)
    cursor += 4; // reference_ID (4)
    final timescale = view.getUint32(cursor);
    cursor += 4;
    if (timescale == 0) return null;

    final int earliestPresentationTime;
    final int firstOffset;
    if (version == 0) {
      if (cursor + 8 > boxSize) return null;
      earliestPresentationTime = view.getUint32(cursor);
      cursor += 4;
      firstOffset = view.getUint32(cursor);
      cursor += 4;
    } else {
      if (cursor + 16 > boxSize) return null;
      earliestPresentationTime = view.getUint64(cursor);
      cursor += 8;
      firstOffset = view.getUint64(cursor);
      cursor += 8;
    }

    if (cursor + 4 > boxSize) return null;
    cursor += 2; // reserved
    final referenceCount = view.getUint16(cursor);
    cursor += 2;
    if (referenceCount == 0 || cursor + referenceCount * 12 > boxSize) {
      return null;
    }

    final entries = <SidxEntry>[];
    var time = earliestPresentationTime;
    var byteOffset = sidxStart + boxSize + firstOffset;

    for (var i = 0; i < referenceCount; i++) {
      final refWord = view.getUint32(cursor);
      final refType = (refWord >> 31) & 1;
      if (refType != 0) {
        // Hierarchical sidx is not supported; skip rather than guess offsets.
        return null;
      }
      final refSize = refWord & 0x7fffffff;
      final duration = view.getUint32(cursor + 4);
      cursor += 12;

      if (refSize == 0) return null;
      final startMs = time * 1000.0 / timescale;
      final endMs = (time + duration) * 1000.0 / timescale;
      final byteEnd = byteOffset + refSize - 1;
      entries.add(
        SidxEntry(
          startMs: startMs,
          endMs: endMs,
          byteStart: byteOffset,
          byteEnd: byteEnd,
        ),
      );
      time += duration;
      byteOffset += refSize;
    }

    return entries.isEmpty ? null : SegmentIndex._(entries);
  }

  /// Returns the subsegment containing [target], or the first subsegment if
  /// [target] precedes the index timeline. Returns `null` if [target] lies past
  /// the indexed media range.
  SidxEntry? entryForTime(Duration target) {
    if (entries.isEmpty) return null;
    final targetMs = target.inMilliseconds.toDouble();
    if (targetMs <= entries.first.startMs) return entries.first;
    var low = 0;
    var high = entries.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final entry = entries[mid];
      if (targetMs < entry.startMs) {
        high = mid - 1;
      } else if (targetMs >= entry.endMs) {
        low = mid + 1;
      } else {
        return entry;
      }
    }
    return null;
  }
}
