import 'package:PiliPlus/utils/danmaku_ad_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DanmakuAdDetector.parseTimestampMs', () {
    test('parses valid 3-digit and 4-digit timestamps', () {
      expect(DanmakuAdDetector.parseTimestampMs('226'), 146000);
      expect(DanmakuAdDetector.parseTimestampMs('225'), 145000);
      expect(DanmakuAdDetector.parseTimestampMs('059'), 59000);
      expect(DanmakuAdDetector.parseTimestampMs('1230'), 750000);
    });

    test('rejects invalid seconds and wrong lengths', () {
      expect(DanmakuAdDetector.parseTimestampMs('666'), isNull);
      expect(DanmakuAdDetector.parseTimestampMs('260'), isNull);
      expect(DanmakuAdDetector.parseTimestampMs('99'), isNull);
      expect(DanmakuAdDetector.parseTimestampMs('12345'), isNull);
      expect(DanmakuAdDetector.parseTimestampMs('abc'), isNull);
    });
  });

  group('DanmakuAdDetector.detectSegments', () {
    test('detects screenshot pattern with two clustered markers', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '我是226工程'),
          const DanmakuAdSample(id: 2, progressMs: 92000, content: '我是225工程'),
        ], videoDurationMs: 318000);

      final segments = detector.detectSegments(videoDurationMs: 318000);
      expect(segments, hasLength(1));
      expect(segments.first.startMs, 91000);
      expect(segments.first.endMs, 145500);
      expect(segments.first.sampleCount, 2);
    });

    test('uses median appear time and mean target time for odd clusters', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 60000, content: '210'),
          const DanmakuAdSample(id: 2, progressMs: 64000, content: '空降212'),
          const DanmakuAdSample(id: 3, progressMs: 80000, content: '211'),
        ]);

      final segments = detector.detectSegments();
      expect(segments, hasLength(1));
      expect(segments.first.startMs, 64000);
      expect(segments.first.endMs, 131000);
      expect(segments.first.sampleCount, 3);
    });

    test('ignores single markers, decimals, and longer numbers', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '我是226工程'),
          const DanmakuAdSample(id: 2, progressMs: 90000, content: '价格1.226万'),
          const DanmakuAdSample(id: 3, progressMs: 90000, content: '编号12265'),
        ]);

      expect(detector.detectSegments(), isEmpty);
    });

    test('deduplicates repeated IDs and repeated numbers in one danmaku', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 42, progressMs: 90000, content: '226 226'),
        ])
        ..addSamples([
          const DanmakuAdSample(id: 42, progressMs: 90000, content: '226 226'),
        ]);

      expect(detector.detectSegments(), isEmpty);
    });

    test('rejects targets outside duration window or past video end', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          // Too short (10s < 15s)
          const DanmakuAdSample(id: 1, progressMs: 60000, content: '110'),
          const DanmakuAdSample(id: 2, progressMs: 60000, content: '110'),
          // Too long (300s > 240s)
          const DanmakuAdSample(id: 3, progressMs: 60000, content: '600'),
          const DanmakuAdSample(id: 4, progressMs: 60000, content: '600'),
          // Past appear time
          const DanmakuAdSample(id: 5, progressMs: 180000, content: '226'),
          const DanmakuAdSample(id: 6, progressMs: 180000, content: '226'),
          // Past video duration
          const DanmakuAdSample(id: 7, progressMs: 120000, content: '320'),
          const DanmakuAdSample(id: 8, progressMs: 120000, content: '320'),
        ], videoDurationMs: 190000);

      expect(detector.detectSegments(videoDurationMs: 190000), isEmpty);
    });

    test('detects multiple separate ad clusters and ignores stray outlier', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 60000, content: '200'),
          const DanmakuAdSample(id: 2, progressMs: 62000, content: '202'),
          // Stray unrelated number near the first cluster
          const DanmakuAdSample(id: 3, progressMs: 63000, content: '130'),
          // Second ad cluster with 4-digit timestamps
          const DanmakuAdSample(id: 4, progressMs: 600000, content: '1110'),
          const DanmakuAdSample(id: 5, progressMs: 606000, content: '1112'),
        ], videoDurationMs: 900000);

      final segments = detector.detectSegments(videoDurationMs: 900000);
      expect(segments, hasLength(2));
      expect(segments[0].startMs, 61000);
      expect(segments[0].endMs, 121000);
      expect(segments[1].startMs, 603000);
      expect(segments[1].endMs, 671000);
    });

    test('reset clears previous state', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '226'),
          const DanmakuAdSample(id: 2, progressMs: 92000, content: '225'),
        ]);
      expect(detector.detectSegments(), hasLength(1));

      detector.reset();
      expect(detector.detectSegments(), isEmpty);
    });
  });
}
