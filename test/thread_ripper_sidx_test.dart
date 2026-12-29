import 'dart:typed_data';

import 'package:PiliPlus/services/thread_ripper/sidx_parser.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _box(String type, List<int> payload, {bool largeSize = false}) {
  final total = (largeSize ? 16 : 8) + payload.length;
  final out = ByteData(total);
  if (largeSize) {
    out.setUint32(0, 1);
    for (var i = 0; i < 4; i++) {
      out.setUint8(4 + i, type.codeUnitAt(i));
    }
    out.setUint64(8, total);
    for (var i = 0; i < payload.length; i++) {
      out.setUint8(16 + i, payload[i]);
    }
  } else {
    out.setUint32(0, total);
    for (var i = 0; i < 4; i++) {
      out.setUint8(4 + i, type.codeUnitAt(i));
    }
    for (var i = 0; i < payload.length; i++) {
      out.setUint8(8 + i, payload[i]);
    }
  }
  return out.buffer.asUint8List();
}

Uint8List _buildSidxBox({
  int version = 0,
  int timescale = 1000,
  int earliestPresentationTime = 0,
  int firstOffset = 0,
  List<(int size, int duration, int refType)> refs = const [],
  bool largeSize = false,
}) {
  final payloadLen =
      4 + // version + flags
      4 + // reference_ID
      4 + // timescale
      (version == 0 ? 8 : 16) + // ept + firstOffset
      4 + // reserved + refCount
      refs.length * 12;
  final data = ByteData(payloadLen);
  var c = 0;
  data.setUint8(c, version);
  c += 4;
  data.setUint32(c, 1); // reference_ID
  c += 4;
  data.setUint32(c, timescale);
  c += 4;
  if (version == 0) {
    data.setUint32(c, earliestPresentationTime);
    c += 4;
    data.setUint32(c, firstOffset);
    c += 4;
  } else {
    data.setUint64(c, earliestPresentationTime);
    c += 8;
    data.setUint64(c, firstOffset);
    c += 8;
  }
  data.setUint16(c, 0);
  c += 2;
  data.setUint16(c, refs.length);
  c += 2;
  for (final (size, duration, refType) in refs) {
    data
      ..setUint32(c, ((refType & 1) << 31) | (size & 0x7fffffff))
      ..setUint32(c + 4, duration)
      ..setUint32(c + 8, 0x90000000);
    c += 12;
  }
  return _box('sidx', data.buffer.asUint8List(), largeSize: largeSize);
}

Uint8List _concat(List<Uint8List> parts) {
  final out = BytesBuilder(copy: false);
  for (final p in parts) {
    out.add(p);
  }
  return out.takeBytes();
}

void main() {
  test('parseByteRange accepts valid ranges and rejects invalid ones', () {
    expect(parseByteRange('992-2155'), (992, 2155));
    expect(parseByteRange(' 0-0 '), (0, 0));
    expect(parseByteRange(null), isNull);
    expect(parseByteRange(''), isNull);
    expect(parseByteRange('100-50'), isNull);
    expect(parseByteRange('bytes=0-10'), isNull);
    expect(parseByteRange('10-'), isNull);
  });

  test('findSidxRange locates complete sidx box after ftyp and moov', () {
    final ftyp = _box('ftyp', List.filled(16, 0));
    final moov = _box('moov', List.filled(40, 1));
    final sidx = _buildSidxBox(
      refs: const [(1000, 5000, 0), (1200, 5000, 0)],
    );
    final file = _concat([ftyp, moov, sidx, Uint8List(32)]);
    final expectedStart = ftyp.length + moov.length;
    expect(
      findSidxRange(file),
      (expectedStart, expectedStart + sidx.length - 1),
    );

    // Truncated sidx returns null.
    expect(findSidxRange(Uint8List.sublistView(file, 0, expectedStart + 10)), isNull);
    // Prefix with no sidx returns null.
    expect(findSidxRange(_concat([ftyp, moov])), isNull);
  });

  test('findSidxRange handles 64-bit largesize boxes', () {
    final ftyp = _box('ftyp', List.filled(12, 0), largeSize: true);
    final sidx = _buildSidxBox(
      largeSize: true,
      refs: const [(500, 2000, 0)],
    );
    final file = _concat([ftyp, sidx]);
    expect(findSidxRange(file), (ftyp.length, ftyp.length + sidx.length - 1));
  });

  test('SegmentIndex parses v0 and v1 boxes and maps timestamps', () {
    final sidxV0 = _buildSidxBox(
      version: 0,
      timescale: 1000,
      earliestPresentationTime: 0,
      firstOffset: 100,
      refs: const [
        (1000, 5000, 0),
        (2000, 5000, 0),
        (1500, 4000, 0),
      ],
    );
    const sidxStart = 120;
    final parsed = SegmentIndex.parse(sidxV0, sidxStart)!;
    final base = sidxStart + sidxV0.length + 100;
    expect(parsed.entries.length, 3);
    expect(parsed.entryForTime(Duration.zero)?.byteStart, base);
    expect(parsed.entryForTime(const Duration(milliseconds: 4999))?.byteStart, base);
    expect(parsed.entryForTime(const Duration(seconds: 5))?.byteStart, base + 1000);
    expect(parsed.entryForTime(const Duration(seconds: 12))?.byteStart, base + 3000);
    expect(parsed.entryForTime(const Duration(seconds: 14)), isNull);

    final sidxV1 = _buildSidxBox(
      version: 1,
      timescale: 90000,
      earliestPresentationTime: 90000, // 1s
      firstOffset: 24,
      refs: const [
        (800, 450000, 0), // 1s..6s
        (900, 450000, 0), // 6s..11s
      ],
    );
    final parsedV1 = SegmentIndex.parse(sidxV1, 0)!;
    final baseV1 = sidxV1.length + 24;
    expect(parsedV1.entryForTime(const Duration(milliseconds: 500))?.byteStart, baseV1);
    expect(parsedV1.entryForTime(const Duration(seconds: 6))?.byteStart, baseV1 + 800);
    expect(parsedV1.entryForTime(const Duration(seconds: 11)), isNull);
  });

  test('SegmentIndex rejects hierarchical or invalid sidx boxes', () {
    final hierarchical = _buildSidxBox(refs: const [(1000, 5000, 1)]);
    expect(SegmentIndex.parse(hierarchical, 0), isNull);

    final zeroTimescale = _buildSidxBox(
      timescale: 0,
      refs: const [(1000, 5000, 0)],
    );
    expect(SegmentIndex.parse(zeroTimescale, 0), isNull);

    final emptyRefs = _buildSidxBox(refs: const []);
    expect(SegmentIndex.parse(emptyRefs, 0), isNull);
  });
}
