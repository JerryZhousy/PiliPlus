import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlPlayerController.shouldOfferSeekUndo', () {
    const duration = Duration(minutes: 10);

    test('returns false when duration is zero or negative', () {
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: Duration.zero,
          to: const Duration(minutes: 2),
          duration: Duration.zero,
        ),
        isFalse,
      );
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: Duration.zero,
          to: const Duration(minutes: 2),
          duration: const Duration(seconds: -1),
        ),
        isFalse,
      );
    });

    test('returns false for seeks shorter than threshold', () {
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: const Duration(seconds: 10),
          to: const Duration(seconds: 39),
          duration: duration,
        ),
        isFalse,
      );
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: const Duration(minutes: 2),
          to: const Duration(minutes: 1, seconds: 45),
          duration: duration,
        ),
        isFalse,
      );
    });

    test('returns true at and above threshold in both directions', () {
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: const Duration(seconds: 10),
          to: const Duration(seconds: 40),
          duration: duration,
        ),
        isTrue,
      );
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: const Duration(minutes: 5),
          to: const Duration(minutes: 3),
          duration: duration,
        ),
        isTrue,
      );
    });

    test('clamps endpoints to video duration before measuring delta', () {
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: const Duration(minutes: 9, seconds: 50),
          to: const Duration(minutes: 12),
          duration: duration,
        ),
        isFalse,
      );
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: const Duration(seconds: -20),
          to: const Duration(seconds: 25),
          duration: duration,
        ),
        isFalse,
      );
      expect(
        PlPlayerController.shouldOfferSeekUndo(
          from: const Duration(seconds: -20),
          to: const Duration(seconds: 35),
          duration: duration,
        ),
        isTrue,
      );
    });
  });
}
