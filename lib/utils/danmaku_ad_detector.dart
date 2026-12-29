import 'dart:collection';
import 'dart:math' as math;

class DanmakuAdSample {
  const DanmakuAdSample({
    this.id,
    required this.progressMs,
    required this.content,
  });

  final int? id;
  final int progressMs;
  final String content;
}

class DanmakuAdSegment {
  const DanmakuAdSegment({
    required this.startMs,
    required this.endMs,
    required this.sampleCount,
  });

  final int startMs;
  final int endMs;
  final int sampleCount;

  String get uuid => 'danmaku:$startMs:$endMs';

  bool overlaps(int otherStartMs, int otherEndMs) =>
      startMs < otherEndMs && endMs > otherStartMs;
}

class _AdCandidate {
  const _AdCandidate({required this.appearMs, required this.targetMs});

  final int appearMs;
  final int targetMs;
}

class _AdCluster {
  _AdCluster(_AdCandidate first)
    : members = [first],
      minAppearMs = first.appearMs,
      maxAppearMs = first.appearMs,
      minTargetMs = first.targetMs,
      maxTargetMs = first.targetMs;

  final List<_AdCandidate> members;
  int minAppearMs;
  int maxAppearMs;
  int minTargetMs;
  int maxTargetMs;

  bool canAccept(
    _AdCandidate c, {
    required int maxAppearWindowMs,
    required int maxTargetSpreadMs,
  }) {
    final nextMinAppear = math.min(minAppearMs, c.appearMs);
    final nextMaxAppear = math.max(maxAppearMs, c.appearMs);
    if (nextMaxAppear - nextMinAppear > maxAppearWindowMs) return false;

    final nextMinTarget = math.min(minTargetMs, c.targetMs);
    final nextMaxTarget = math.max(maxTargetMs, c.targetMs);
    return nextMaxTarget - nextMinTarget <= maxTargetSpreadMs;
  }

  void add(_AdCandidate c) {
    members.add(c);
    if (c.appearMs < minAppearMs) minAppearMs = c.appearMs;
    if (c.appearMs > maxAppearMs) maxAppearMs = c.appearMs;
    if (c.targetMs < minTargetMs) minTargetMs = c.targetMs;
    if (c.targetMs > maxTargetMs) maxTargetMs = c.targetMs;
  }
}

/// Detects likely sponsor/ad end-time clusters from raw danmaku text
/// containing standalone 3-4 digit timestamps (e.g. `226` -> 2:26).
class DanmakuAdDetector {
  DanmakuAdDetector({
    this.minClusterSize = 2,
    this.minDurationMs = 15 * 1000,
    this.maxDurationMs = 240 * 1000,
    this.maxAppearWindowMs = 30 * 1000,
    this.maxTargetSpreadMs = 15 * 1000,
  });

  static final RegExp _digitTimestampRegExp = RegExp(
    r'(?<![\d.])(\d{3,4})(?![\d.])',
  );

  final int minClusterSize;
  final int minDurationMs;
  final int maxDurationMs;
  final int maxAppearWindowMs;
  final int maxTargetSpreadMs;

  final Set<int> _seenIds = HashSet<int>();
  final Set<String> _seenFallbacks = HashSet<String>();
  final List<_AdCandidate> _candidates = <_AdCandidate>[];

  static int? parseTimestampMs(String digits) {
    if (digits.length != 3 && digits.length != 4) return null;
    final raw = int.tryParse(digits);
    if (raw == null) return null;
    final minutes = raw ~/ 100;
    final seconds = raw % 100;
    if (seconds >= 60) return null;
    return (minutes * 60 + seconds) * 1000;
  }

  void reset() {
    _seenIds.clear();
    _seenFallbacks.clear();
    _candidates.clear();
  }

  /// Adds raw danmaku samples. Returns `true` if any new valid candidate
  /// timestamps were recorded.
  bool addSamples(
    Iterable<DanmakuAdSample> samples, {
    int? videoDurationMs,
  }) {
    var added = false;
    final hasDuration = videoDurationMs != null && videoDurationMs > 0;

    for (final sample in samples) {
      if (sample.id != null && sample.id != 0) {
        if (!_seenIds.add(sample.id!)) continue;
      } else {
        if (!_seenFallbacks.add('${sample.progressMs}|${sample.content}')) {
          continue;
        }
      }

      if (sample.content.isEmpty) continue;
      final matches = _digitTimestampRegExp.allMatches(sample.content);
      if (matches.isEmpty) continue;

      final uniqueTargets = <int>{};
      for (final match in matches) {
        final targetMs = parseTimestampMs(match.group(1)!);
        if (targetMs == null) continue;
        if (targetMs <= sample.progressMs) continue;
        final deltaMs = targetMs - sample.progressMs;
        if (deltaMs < minDurationMs || deltaMs > maxDurationMs) continue;
        if (hasDuration && targetMs > videoDurationMs) continue;
        if (uniqueTargets.add(targetMs)) {
          _candidates.add(
            _AdCandidate(appearMs: sample.progressMs, targetMs: targetMs),
          );
          added = true;
        }
      }
    }

    return added;
  }

  List<DanmakuAdSegment> detectSegments({int? videoDurationMs}) {
    if (_candidates.length < minClusterSize) return const <DanmakuAdSegment>[];

    final sorted = _candidates.toList(growable: false)
      ..sort((a, b) {
        final cmp = a.appearMs.compareTo(b.appearMs);
        return cmp != 0 ? cmp : a.targetMs.compareTo(b.targetMs);
      });

    final clusters = <_AdCluster>[];
    for (final candidate in sorted) {
      _AdCluster? bestCluster;
      var bestDistance = maxTargetSpreadMs + 1;

      for (final cluster in clusters) {
        if (!cluster.canAccept(
          candidate,
          maxAppearWindowMs: maxAppearWindowMs,
          maxTargetSpreadMs: maxTargetSpreadMs,
        )) {
          continue;
        }
        final centerTarget =
            (cluster.minTargetMs + cluster.maxTargetMs) ~/ 2;
        final dist = (candidate.targetMs - centerTarget).abs();
        if (dist < bestDistance) {
          bestDistance = dist;
          bestCluster = cluster;
        }
      }

      if (bestCluster != null) {
        bestCluster.add(candidate);
      } else {
        clusters.add(_AdCluster(candidate));
      }
    }

    final hasDuration = videoDurationMs != null && videoDurationMs > 0;
    final segments = <DanmakuAdSegment>[];
    for (final cluster in clusters) {
      if (cluster.members.length < minClusterSize) continue;

      final appearTimes = cluster.members.map((e) => e.appearMs).toList()
        ..sort();
      final mid = appearTimes.length ~/ 2;
      final startMs = appearTimes.length.isOdd
          ? appearTimes[mid]
          : (appearTimes[mid - 1] + appearTimes[mid]) ~/ 2;

      var targetSum = 0;
      for (final member in cluster.members) {
        targetSum += member.targetMs;
      }
      final endMs = (targetSum / cluster.members.length).round();

      if (endMs - startMs < minDurationMs) continue;
      if (hasDuration && endMs > videoDurationMs) continue;

      segments.add(
        DanmakuAdSegment(
          startMs: startMs,
          endMs: endMs,
          sampleCount: cluster.members.length,
        ),
      );
    }

    if (segments.length <= 1) return segments;

    // Resolve overlapping clusters by preferring the larger sample count.
    segments.sort((a, b) {
      final cmp = b.sampleCount.compareTo(a.sampleCount);
      return cmp != 0 ? cmp : a.startMs.compareTo(b.startMs);
    });
    final resolved = <DanmakuAdSegment>[];
    for (final seg in segments) {
      final overlaps = resolved.any((r) => r.overlaps(seg.startMs, seg.endMs));
      if (!overlaps) {
        resolved.add(seg);
      }
    }
    resolved.sort((a, b) => a.startMs.compareTo(b.startMs));
    return resolved;
  }
}
