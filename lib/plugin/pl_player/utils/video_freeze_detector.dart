/// Detects a video track that stopped producing frames while audio playback
/// continues: the playback position advances while `video-pts` stays the same.
class VideoFreezeDetector {
  VideoFreezeDetector({this.stuckSamples = 3, this.healthySamples = 20});

  final int stuckSamples;
  final int healthySamples;

  int _stuck = 0;
  int _healthy = 0;
  double? _lastPts;
  int _lastPositionMs = -1;

  /// Feeds one sample. Returns true once the video has been frozen for
  /// [stuckSamples] consecutive samples while the position kept advancing.
  bool sample({required int positionMs, required double? pts}) {
    if (pts == null || !pts.isFinite) {
      reset();
      return false;
    }
    final advanced = _lastPositionMs >= 0 && positionMs > _lastPositionMs;
    final frozen = _lastPts != null && pts == _lastPts;
    _lastPositionMs = positionMs;
    _lastPts = pts;
    if (frozen && advanced) {
      _healthy = 0;
      if (++_stuck >= stuckSamples) {
        _stuck = 0;
        return true;
      }
      return false;
    }
    _stuck = 0;
    if (advanced) _healthy++;
    return false;
  }

  /// Returns whether playback has been healthy for [healthySamples] samples,
  /// clearing the count when it does.
  bool takeHealthyRun() {
    if (_healthy < healthySamples) return false;
    _healthy = 0;
    return true;
  }

  void reset() {
    _stuck = 0;
    _healthy = 0;
    _lastPts = null;
    _lastPositionMs = -1;
  }
}
