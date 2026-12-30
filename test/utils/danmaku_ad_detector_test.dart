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
    test('detects screenshot pattern with two strong context markers', () {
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

    test('detects clock format markers (m:ss and m分s秒)', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 60000, content: '2:10'),
          const DanmakuAdSample(id: 2, progressMs: 64000, content: '空降2分12秒'),
          const DanmakuAdSample(id: 3, progressMs: 70000, content: '2：11'),
        ]);

      final segments = detector.detectSegments();
      expect(segments, hasLength(1));
      expect(segments.first.startMs, 64000);
      expect(segments.first.endMs, 131000);
      expect(segments.first.sampleCount, 3);
    });

    test('rejects unrelated chatter numbers and unit suffixes', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '这炮226穿深'),
          const DanmakuAdSample(id: 2, progressMs: 91000, content: '我有226万'),
          const DanmakuAdSample(id: 3, progressMs: 92000, content: '到226米了'),
          const DanmakuAdSample(id: 4, progressMs: 93000, content: '价格1.226万'),
          const DanmakuAdSample(id: 5, progressMs: 94000, content: '编号12265'),
          const DanmakuAdSample(id: 6, progressMs: 95000, content: '到300元'),
        ]);

      expect(detector.detectSegments(), isEmpty);
    });

    test('requires at least 4 samples for bare standalone numbers', () {
      final tooFew = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '226'),
          const DanmakuAdSample(id: 2, progressMs: 92000, content: '225'),
          const DanmakuAdSample(id: 3, progressMs: 94000, content: '226'),
        ]);
      expect(tooFew.detectSegments(), isEmpty);

      final enough = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '226'),
          const DanmakuAdSample(id: 2, progressMs: 92000, content: '225'),
          const DanmakuAdSample(id: 3, progressMs: 94000, content: '226'),
          const DanmakuAdSample(id: 4, progressMs: 96000, content: '227'),
        ]);
      final segments = enough.detectSegments();
      expect(segments, hasLength(1));
      expect(segments.first.startMs, 93000);
      expect(segments.first.endMs, 146000);
    });

    test('ignores bare memes, repdigits, and round hundreds', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '233'),
          const DanmakuAdSample(id: 2, progressMs: 91000, content: '233'),
          const DanmakuAdSample(id: 3, progressMs: 92000, content: '233'),
          const DanmakuAdSample(id: 4, progressMs: 93000, content: '233'),
          const DanmakuAdSample(id: 5, progressMs: 90000, content: '300'),
          const DanmakuAdSample(id: 6, progressMs: 91000, content: '300'),
          const DanmakuAdSample(id: 7, progressMs: 92000, content: '300'),
          const DanmakuAdSample(id: 8, progressMs: 93000, content: '300'),
          const DanmakuAdSample(id: 9, progressMs: 90000, content: '222'),
          const DanmakuAdSample(id: 10, progressMs: 91000, content: '222'),
          const DanmakuAdSample(id: 11, progressMs: 92000, content: '222'),
          const DanmakuAdSample(id: 12, progressMs: 93000, content: '222'),
        ]);

      expect(detector.detectSegments(), isEmpty);
    });

    test('deduplicates repeated IDs and repeated numbers in one danmaku', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 42, progressMs: 90000, content: '空降226 226'),
        ])
        ..addSamples([
          const DanmakuAdSample(id: 42, progressMs: 90000, content: '空降226 226'),
        ]);

      expect(detector.detectSegments(), isEmpty);
    });

    test('enforces tighter duration, appear window, and target spread', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          // Too short (15s < 20s)
          const DanmakuAdSample(id: 1, progressMs: 60000, content: '空降115'),
          const DanmakuAdSample(id: 2, progressMs: 60000, content: '空降115'),
          // Too long (200s > 180s)
          const DanmakuAdSample(id: 3, progressMs: 60000, content: '空降420'),
          const DanmakuAdSample(id: 4, progressMs: 60000, content: '空降420'),
          // Appear window too wide (25s > 20s)
          const DanmakuAdSample(id: 5, progressMs: 60000, content: '空降220'),
          const DanmakuAdSample(id: 6, progressMs: 85000, content: '空降220'),
          // Target spread too wide (12s > 8s)
          const DanmakuAdSample(id: 7, progressMs: 100000, content: '空降300'),
          const DanmakuAdSample(id: 8, progressMs: 102000, content: '空降312'),
          // Past appear time
          const DanmakuAdSample(id: 9, progressMs: 180000, content: '空降226'),
          const DanmakuAdSample(id: 10, progressMs: 180000, content: '空降226'),
          // Past video duration
          const DanmakuAdSample(id: 11, progressMs: 120000, content: '空降320'),
          const DanmakuAdSample(id: 12, progressMs: 120000, content: '空降320'),
        ], videoDurationMs: 190000);

      expect(detector.detectSegments(videoDurationMs: 190000), isEmpty);
    });

    test('detects multiple separate ad clusters and ignores stray outlier', () {
      final detector = DanmakuAdDetector()
        ..addSamples([
          const DanmakuAdSample(id: 1, progressMs: 60000, content: '空降200'),
          const DanmakuAdSample(id: 2, progressMs: 62000, content: '→202'),
          // Stray unrelated marker near the first cluster
          const DanmakuAdSample(id: 3, progressMs: 63000, content: '空降130'),
          // Second ad cluster with 4-digit timestamps
          const DanmakuAdSample(id: 4, progressMs: 600000, content: '我是1110工程'),
          const DanmakuAdSample(id: 5, progressMs: 606000, content: '1112谢我'),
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
          const DanmakuAdSample(id: 1, progressMs: 90000, content: '我是226工程'),
          const DanmakuAdSample(id: 2, progressMs: 92000, content: '我是225工程'),
        ]);
      expect(detector.detectSegments(), hasLength(1));

      detector.reset();
      expect(detector.detectSegments(), isEmpty);
    });
  });
}
