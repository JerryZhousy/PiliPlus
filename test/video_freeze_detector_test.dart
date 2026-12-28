import 'package:PiliPlus/plugin/pl_player/utils/video_freeze_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detects frozen video while playback position advances', () {
    final detector = VideoFreezeDetector();
    expect(detector.sample(positionMs: 1000, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 2500, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 4000, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 5500, pts: 1.0), isTrue);
  });

  test('changing video pts keeps playback healthy', () {
    final detector = VideoFreezeDetector();
    expect(detector.sample(positionMs: 1000, pts: 1.0), isFalse);
    for (var i = 1; i <= 10; i++) {
      expect(
        detector.sample(positionMs: 1000 + i * 1500, pts: 1.0 + i),
        isFalse,
      );
    }
  });

  test('a stalled position does not count as a frozen video', () {
    final detector = VideoFreezeDetector();
    expect(detector.sample(positionMs: 1000, pts: 1.0), isFalse);
    for (var i = 0; i < 5; i++) {
      expect(detector.sample(positionMs: 1000, pts: 1.0), isFalse);
    }
  });

  test('invalid pts resets accumulated samples', () {
    final detector = VideoFreezeDetector();
    expect(detector.sample(positionMs: 1000, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 2500, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 4000, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 5500, pts: null), isFalse);
    expect(detector.sample(positionMs: 7000, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 8500, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 10000, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 11500, pts: 1.0), isTrue);
  });

  test('reports a healthy run once enough samples pass', () {
    final detector = VideoFreezeDetector(healthySamples: 4);
    expect(detector.sample(positionMs: 1000, pts: 1.0), isFalse);
    for (var i = 1; i <= 4; i++) {
      expect(
        detector.sample(positionMs: 1000 + i * 1500, pts: 1.0 + i),
        isFalse,
      );
    }
    expect(detector.takeHealthyRun(), isTrue);
    expect(detector.takeHealthyRun(), isFalse);
  });

  test('reset clears pending samples and healthy count', () {
    final detector = VideoFreezeDetector(healthySamples: 3);
    expect(detector.sample(positionMs: 1000, pts: 1.0), isFalse);
    expect(detector.sample(positionMs: 2500, pts: 2.0), isFalse);
    expect(detector.sample(positionMs: 4000, pts: 3.0), isFalse);
    expect(detector.sample(positionMs: 5500, pts: 4.0), isFalse);
    detector.reset();
    expect(detector.takeHealthyRun(), isFalse);
    expect(detector.sample(positionMs: 7000, pts: 5.0), isFalse);
    expect(detector.sample(positionMs: 8500, pts: 5.0), isFalse);
    expect(detector.sample(positionMs: 10000, pts: 5.0), isFalse);
    expect(detector.sample(positionMs: 11500, pts: 5.0), isTrue);
  });
}
