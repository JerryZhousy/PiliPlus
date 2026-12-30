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
  const _AdCandidate({
    required this.appearMs,
    required this.targetMs,
    required this.isStrong,
  });

  final int appearMs;
  final int targetMs;
  final bool isStrong;
}

class _AdCluster {
  _AdCluster(_AdCandidate first)
    : members = [first],
      minAppearMs = first.appearMs,
      maxAppearMs = first.appearMs,
      minTargetMs = first.targetMs,
      maxTargetMs = first.targetMs,
      strongCount = first.isStrong ? 1 : 0;

  final List<_AdCandidate> members;
  int minAppearMs;
  int maxAppearMs;
  int minTargetMs;
  int maxTargetMs;
  int strongCount;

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
    if (c.isStrong) strongCount++;
    if (c.appearMs < minAppearMs) minAppearMs = c.appearMs;
    if (c.appearMs > maxAppearMs) maxAppearMs = c.appearMs;
    if (c.targetMs < minTargetMs) minTargetMs = c.targetMs;
    if (c.targetMs > maxTargetMs) maxTargetMs = c.targetMs;
  }
}

/// Detects likely sponsor/ad end-time clusters conservatively from raw danmaku.
///
/// Matches either:
/// - High-confidence markers (`m:ss`, `m分s秒`, or 3-4 digit timestamps paired
///   with ad-skip context such as `我是226工程` / `空降226` / `226谢我`), needing
///   at least [minStrongClusterSize] agreeing samples.
/// - Pure standalone 3-4 digit numbers (excluding memes, repdigits, and round
///   hundreds), needing at least [minWeakClusterSize] agreeing samples.
class DanmakuAdDetector {
  DanmakuAdDetector({
    this.minStrongClusterSize = 2,
    this.minWeakClusterSize = 4,
    this.minDurationMs = 20 * 1000,
    this.maxDurationMs = 180 * 1000,
    this.maxAppearWindowMs = 20 * 1000,
    this.maxTargetSpreadMs = 8 * 1000,
  });

  // Standard clock timestamps such as `2:26`, `02：26`, `2分26`, `2分26秒`.
  static final RegExp _clockColonRegExp = RegExp(
    r'(?<!\d)(\d{1,2})\s*[:：]\s*([0-5]\d)(?!\d)',
  );
  static final RegExp _clockChineseRegExp = RegExp(
    r'(?<!\d)(\d{1,2})\s*分\s*([0-5]\d)(?:\s*秒)?(?!\d)',
  );

  // Common unit suffixes that disqualify a number as a timestamp.
  static const _unitLookahead =
      r'(?!\s*(?:米|千米|公里|厘米|毫米|克|千克|公斤|吨|斤|两|块|元|角|毛|万|亿|千|百|倍|穿|伤|血|帧|度|级|层|号|年|月|日|岁|人|个|只|台|辆|发|颗|枚|把|件|条|张|次|遍|局|场|章|集|话|页|楼|区|服|w|W|k|K|m|M|mm|cm|km|kg|g|fps|FPS|ms|%|％))';

  // High-confidence prefix/suffix contexts for compact 3-4 digit timestamps.
  static final RegExp _prefixContextRegExp = RegExp(
    '(?:我是|呼叫|感谢|谢谢你?|空降|跳转?|直达|快进|跳过|拉到|拖到|去|到|至|在|→|->|➡|›|》)\\s*(\\d{3,4})(?![\\d.])$_unitLookahead',
  );
  static final RegExp _suffixContextRegExp = RegExp(
    '(?<![\\d.])(\\d{3,4})\\s*(?:工程|指挥部|谢我|不谢|谢|见|结束|恢复|正文|归来|起飞|出发|空降)',
  );

  // Standalone 3-4 digit message with optional light punctuation.
  static final RegExp _bareDigitsRegExp = RegExp(
    r'^\s*(\d{3,4})\s*[!！。.~～?？]*\s*$',
  );

  static const Set<int> _blockedBareNumbers = {
    233,
    250,
    404,
    520,
    114,
    514,
    1314,
    1919,
    810,
    2333,
    1234,
  };

  final int minStrongClusterSize;
  final int minWeakClusterSize;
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

  static bool _isNoiseBareNumber(String digits) {
    final raw = int.tryParse(digits);
    if (raw == null) return true;
    if (_blockedBareNumbers.contains(raw)) return true;
    if (raw % 100 == 0) return true; // e.g. 100, 200, 300, 1000
    final first = digits[0];
    if (digits.split('').every((ch) => ch == first)) return true; // repdigits
    return false;
  }

  static Map<int, bool> _extractTargets(String content) {
    final targets = <int, bool>{};

    void addStrong(int? ms) {
      if (ms != null) targets[ms] = true;
    }

    for (final match in _clockColonRegExp.allMatches(content)) {
      final min = int.tryParse(match.group(1)!);
      final sec = int.tryParse(match.group(2)!);
      if (min != null && sec != null && sec < 60) {
        addStrong((min * 60 + sec) * 1000);
      }
    }
    for (final match in _clockChineseRegExp.allMatches(content)) {
      final min = int.tryParse(match.group(1)!);
      final sec = int.tryParse(match.group(2)!);
      if (min != null && sec != null && sec < 60) {
        addStrong((min * 60 + sec) * 1000);
      }
    }
    for (final match in _prefixContextRegExp.allMatches(content)) {
      addStrong(parseTimestampMs(match.group(1)!));
    }
    for (final match in _suffixContextRegExp.allMatches(content)) {
      addStrong(parseTimestampMs(match.group(1)!));
    }

    if (targets.isEmpty) {
      final bareMatch = _bareDigitsRegExp.firstMatch(content);
      if (bareMatch != null) {
        final digits = bareMatch.group(1)!;
        if (!_isNoiseBareNumber(digits)) {
          final ms = parseTimestampMs(digits);
          if (ms != null) {
            targets[ms] = false;
          }
        }
      }
    }

    return targets;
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
      final targets = _extractTargets(sample.content);
      if (targets.isEmpty) continue;

      for (final entry in targets.entries) {
        final targetMs = entry.key;
        if (targetMs <= sample.progressMs) continue;
        final deltaMs = targetMs - sample.progressMs;
        if (deltaMs < minDurationMs || deltaMs > maxDurationMs) continue;
        if (hasDuration && targetMs > videoDurationMs) continue;
        _candidates.add(
          _AdCandidate(
            appearMs: sample.progressMs,
            targetMs: targetMs,
            isStrong: entry.value,
          ),
        );
        added = true;
      }
    }

    return added;
  }

  List<DanmakuAdSegment> detectSegments({int? videoDurationMs}) {
    if (_candidates.length < minStrongClusterSize) {
      return const <DanmakuAdSegment>[];
    }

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
      final hasEnoughStrong = cluster.strongCount >= minStrongClusterSize;
      final hasEnoughWeak = cluster.members.length >= minWeakClusterSize;
      if (!hasEnoughStrong && !hasEnoughWeak) continue;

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
