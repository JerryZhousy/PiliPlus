import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/services/thread_ripper/range_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _box(String type, List<int> payload) {
  final out = ByteData(8 + payload.length);
  out.setUint32(0, out.lengthInBytes);
  for (var i = 0; i < 4; i++) {
    out.setUint8(4 + i, type.codeUnitAt(i));
  }
  for (var i = 0; i < payload.length; i++) {
    out.setUint8(8 + i, payload[i]);
  }
  return out.buffer.asUint8List();
}

Uint8List _buildFmp4({
  required int segmentCount,
  required int segmentSize,
  required int segmentDurationMs,
}) {
  final ftyp = _box('ftyp', List.filled(16, 0x11));
  final moov = _box('moov', List.filled(48, 0x22));
  final payload = ByteData(16 + 4 + 4 + segmentCount * 12)
    ..setUint8(0, 0) // version
    ..setUint32(4, 1) // reference_ID
    ..setUint32(8, 1000) // timescale = 1ms
    ..setUint32(12, 0) // ept
    ..setUint32(16, 0) // first_offset
    ..setUint16(20, 0) // reserved
    ..setUint16(22, segmentCount);
  var c = 24;
  for (var i = 0; i < segmentCount; i++) {
    payload
      ..setUint32(c, segmentSize)
      ..setUint32(c + 4, segmentDurationMs)
      ..setUint32(c + 8, 0x90000000);
    c += 12;
  }
  final sidx = _box('sidx', payload.buffer.asUint8List());
  final media = Uint8List(segmentCount * segmentSize);
  for (var i = 0; i < media.length; i++) {
    media[i] = (i * 31 + 7) & 0xff;
  }
  final out = BytesBuilder(copy: false)
    ..add(ftyp)
    ..add(moov)
    ..add(sidx)
    ..add(media);
  return out.takeBytes();
}

Future<Uint8List> _fetchRange(String url, String range) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.rangeHeader, range);
    final resp = await req.close();
    expect(resp.statusCode, HttpStatus.partialContent);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('prefetchTime caches target segment and skips duplicate upstream fetches',
      () async {
    const segSize = 1024 * 1024; // 1 MiB per 5s segment
    const segCount = 6; // 6 MiB media (> 4 MiB video prefetch cap)
    final body = _buildFmp4(
      segmentCount: segCount,
      segmentSize: segSize,
      segmentDurationMs: 5000,
    );
    const sidxEnd = 24 + 56 + (8 + 24 + segCount * 12) - 1;
    const mediaStart = sidxEnd + 1;
    // Target second 5 => segment 1.
    const targetStart = mediaStart + segSize;
    final requests = <(int, int)>[];

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(
        req.headers.value(HttpHeaders.rangeHeader) ?? '',
      )!;
      final start = int.parse(match[1]!);
      final end = int.parse(match[2]!);
      requests.add((start, end));
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${body.length}',
      );
      req.response.add(Uint8List.sublistView(body, start, end + 1));
      await req.response.close();
    });

    final proxy = RipperRangeProxy(
      concurrency: 4,
      userAgent: 'test',
    );
    await proxy.start();
    addTearDown(proxy.close);

    final trackUrl = proxy.registerCandidates(
      [Uri.parse('http://127.0.0.1:${server.port}/video.m4s')],
      originals: [Uri.parse('http://127.0.0.1:${server.port}/video.m4s')],
    );

    // Initial playback probe discovers file length and caches headBytes (incl. sidx).
    final head = await _fetchRange(trackUrl, 'bytes=0-65535');
    expect(head, Uint8List.sublistView(body, 0, 65536));

    requests.clear();
    proxy.prefetchTime(const Duration(seconds: 5));
    // Give the local loopback prefetch enough time to finish 4 MiB.
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final prefetchReqCount = requests.length;
    expect(prefetchReqCount, greaterThan(0));
    expect(
      requests.any((r) => r.$1 == targetStart),
      isTrue,
      reason: 'prefetch should start at the target segment byte offset',
    );

    // Calling prefetchTime again for the same segment should not refetch.
    proxy.prefetchTime(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(requests.length, prefetchReqCount);

    // Seeking to the target offset serves the cached 4 MiB without re-fetching it,
    // and seamlessly downloads the remaining tail up to EOF.
    requests.clear();
    final fullTail = await _fetchRange(
      trackUrl,
      'bytes=$targetStart-${body.length - 1}',
    );
    expect(fullTail, Uint8List.sublistView(body, targetStart));
    expect(
      requests.every((r) => r.$1 >= targetStart + 4 * 1024 * 1024),
      isTrue,
      reason: 'upstream should only be asked for bytes beyond the 4 MiB cache',
    );

    // Seeking inside the cached range also hits the cache.
    requests.clear();
    const midOffset = targetStart + 512 * 1024;
    const midEnd = targetStart + 2 * 1024 * 1024 - 1;
    final midSlice = await _fetchRange(trackUrl, 'bytes=$midOffset-$midEnd');
    expect(midSlice, Uint8List.sublistView(body, midOffset, midEnd + 1));
    expect(requests, isEmpty);
  });

  test('seek during in-flight prefetch delivers prefix and completes cleanly',
      () async {
    const segSize = 1024 * 1024;
    const segCount = 4;
    final body = _buildFmp4(
      segmentCount: segCount,
      segmentSize: segSize,
      segmentDurationMs: 5000,
    );
    const mediaStart = 24 + 56 + (8 + 24 + segCount * 12);
    const targetStart = mediaStart + segSize;
    final gate = Completer<void>();

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(
        req.headers.value(HttpHeaders.rangeHeader) ?? '',
      )!;
      final start = int.parse(match[1]!);
      final end = int.parse(match[2]!);
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${body.length}',
      );
      if (start == targetStart && !gate.isCompleted) {
        // Send half a chunk then hold so the prefetch is mid-flight when seek arrives.
        final mid = start + 128 * 1024;
        req.response.add(Uint8List.sublistView(body, start, mid));
        await req.response.flush();
        await gate.future;
        req.response.add(Uint8List.sublistView(body, mid, end + 1));
      } else {
        req.response.add(Uint8List.sublistView(body, start, end + 1));
      }
      await req.response.close();
    });

    final proxy = RipperRangeProxy(
      concurrency: 4,
      userAgent: 'test',
    );
    await proxy.start();
    addTearDown(proxy.close);

    final trackUrl = proxy.registerCandidates(
      [Uri.parse('http://127.0.0.1:${server.port}/video.m4s')],
      originals: [Uri.parse('http://127.0.0.1:${server.port}/video.m4s')],
    );

    await _fetchRange(trackUrl, 'bytes=0-65535');

    proxy.prefetchTime(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 80));

    // Seek arrives while prefetch is stalled mid-chunk.
    final result = await _fetchRange(
      trackUrl,
      'bytes=$targetStart-${targetStart + 256 * 1024 - 1}',
    );
    if (!gate.isCompleted) gate.complete();
    expect(
      result,
      Uint8List.sublistView(body, targetStart, targetStart + 256 * 1024),
    );
  });

  test('explicit indexRange fetches sidx beyond initial 64 KiB head', () async {
    const segSize = 512 * 1024;
    const segCount = 4;
    final ftyp = _box('ftyp', List.filled(16, 0x11));
    final moov = _box('moov', List.filled(70 * 1024, 0x22)); // > 64 KiB
    final payload = ByteData(16 + 4 + 4 + segCount * 12)
      ..setUint8(0, 0)
      ..setUint32(4, 1)
      ..setUint32(8, 1000)
      ..setUint32(12, 0)
      ..setUint32(16, 0)
      ..setUint16(20, 0)
      ..setUint16(22, segCount);
    for (var i = 0; i < segCount; i++) {
      final c = 24 + i * 12;
      payload
        ..setUint32(c, segSize)
        ..setUint32(c + 4, 5000)
        ..setUint32(c + 8, 0x90000000);
    }
    final sidx = _box('sidx', payload.buffer.asUint8List());
    final sidxStart = ftyp.length + moov.length;
    final sidxEnd = sidxStart + sidx.length - 1;
    final mediaStart = sidxEnd + 1;
    final targetStart = mediaStart + segSize;
    final media = Uint8List(segCount * segSize);
    for (var i = 0; i < media.length; i++) {
      media[i] = (i * 17 + 3) & 0xff;
    }
    final body = (BytesBuilder(copy: false)
          ..add(ftyp)
          ..add(moov)
          ..add(sidx)
          ..add(media))
        .takeBytes();
    final requests = <(int, int)>[];

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(
        req.headers.value(HttpHeaders.rangeHeader) ?? '',
      )!;
      final start = int.parse(match[1]!);
      final end = int.parse(match[2]!);
      requests.add((start, end));
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${body.length}',
      );
      req.response.add(Uint8List.sublistView(body, start, end + 1));
      await req.response.close();
    });

    final proxy = RipperRangeProxy(concurrency: 4, userAgent: 'test');
    await proxy.start();
    addTearDown(proxy.close);

    final trackUrl = proxy.registerCandidates(
      [Uri.parse('http://127.0.0.1:${server.port}/video.m4s')],
      originals: [Uri.parse('http://127.0.0.1:${server.port}/video.m4s')],
      indexRange: (sidxStart, sidxEnd),
    );

    await _fetchRange(trackUrl, 'bytes=0-65535');
    requests.clear();

    proxy.prefetchTime(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(requests.any((r) => r.$1 == sidxStart && r.$2 == sidxEnd), isTrue);

    requests.clear();
    final cached = await _fetchRange(
      trackUrl,
      'bytes=$targetStart-${targetStart + segSize - 1}',
    );
    expect(cached, Uint8List.sublistView(body, targetStart, targetStart + segSize));
    expect(requests, isEmpty);
  });
}
