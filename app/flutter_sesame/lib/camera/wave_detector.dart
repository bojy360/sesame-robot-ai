/// One recognized hand in a camera frame.
class HandSample {
  const HandSample({
    required this.timeMs,
    required this.x,
    required this.openPalm,
  });

  final int timeMs;

  /// Hand centre, 0 (left) to 1 (right) of the frame.
  final double x;

  /// MediaPipe classified the hand as `Open_Palm`.
  final bool openPalm;
}

/// Detects a wave: an open hand swinging left and right. A swing counts
/// once the hand moves back from its furthest point by [minSwing]; a wave
/// needs [minReversals] such turns within [windowMs], each at most
/// [maxSwingMs] after the previous one (slow body sway is not a wave), with
/// the palm open in at least [minOpenRatio] of the frames (fast motion
/// blurs the hand, so not every frame classifies as open).
class WaveDetector {
  WaveDetector({
    this.windowMs = 2000,
    this.minSwing = 0.06,
    this.minReversals = 2,
    this.minOpenRatio = 0.4,
    this.maxGapMs = 600,
    this.maxSwingMs = 700,
  });

  final int windowMs;
  final double minSwing;
  final int minReversals;
  final double minOpenRatio;

  /// A hand missing for longer than this ends the current wave attempt.
  final int maxGapMs;

  /// Longest time from one turn of the hand to the next.
  final int maxSwingMs;

  final _samples = <HandSample>[];

  void reset() => _samples.clear();

  /// Feeds one frame ([hand] is `null` when no hand is visible) and returns
  /// true when it completes a wave. The detector resets after a wave.
  bool add(int timeMs, HandSample? hand) {
    if (hand == null) {
      if (_samples.isNotEmpty && timeMs - _samples.last.timeMs > maxGapMs) {
        reset();
      }
      return false;
    }
    if (_samples.isNotEmpty && hand.timeMs - _samples.last.timeMs > maxGapMs) {
      reset();
    }
    _samples
      ..add(hand)
      ..removeWhere((s) => hand.timeMs - s.timeMs > windowMs);
    final open = _samples.where((s) => s.openPalm).length;
    if (open < _samples.length * minOpenRatio) return false;
    if (_reversals() < minReversals) return false;
    reset();
    return true;
  }

  /// Longest run of quick direction changes of at least [minSwing] in the
  /// window.
  int _reversals() {
    var reversals = 0;
    var best = 0;
    var extreme = _samples.first.x;
    var direction = 0; // +1 moving right, -1 moving left, 0 not yet known.
    var lastTurnMs = _samples.first.timeMs;
    for (final sample in _samples.skip(1)) {
      final delta = sample.x - extreme;
      if (direction >= 0 && sample.x > extreme ||
          direction <= 0 && sample.x < extreme) {
        // Still moving the same way (or the first move): extend the swing.
        if (direction == 0 && delta.abs() >= minSwing) {
          direction = delta > 0 ? 1 : -1;
          lastTurnMs = sample.timeMs;
        }
        if (direction != 0) extreme = sample.x;
        continue;
      }
      if (direction != 0 && delta.abs() >= minSwing) {
        // A slow swing starts a new run with this turn.
        reversals = sample.timeMs - lastTurnMs > maxSwingMs ? 1 : reversals + 1;
        best = reversals > best ? reversals : best;
        direction = -direction;
        extreme = sample.x;
        lastTurnMs = sample.timeMs;
      }
    }
    return best;
  }
}
