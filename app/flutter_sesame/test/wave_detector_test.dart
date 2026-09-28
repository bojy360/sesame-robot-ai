import 'package:flutter_sesame/camera/wave_detector.dart';
import 'package:flutter_test/flutter_test.dart';

/// Feeds hand positions at ~7 fps (the robot stream's rate) and returns the
/// indexes of the frames that completed a wave.
List<int> feed(
  WaveDetector detector,
  List<double?> xs, {
  bool openPalm = true,
  int stepMs = 140,
}) {
  final waves = <int>[];
  for (var i = 0; i < xs.length; i++) {
    final x = xs[i];
    final t = i * stepMs;
    final hand = x == null
        ? null
        : HandSample(timeMs: t, x: x, openPalm: openPalm);
    if (detector.add(t, hand)) waves.add(i);
  }
  return waves;
}

void main() {
  test('an open hand swinging right, left, right is a wave', () {
    final waves = feed(WaveDetector(), [
      0.5,
      0.58,
      0.65,
      0.55,
      0.45,
      0.55,
      0.66,
    ]);
    expect(waves, [5]);
  });

  test('a still or slowly drifting hand is not a wave', () {
    expect(feed(WaveDetector(), List.filled(20, 0.5)), isEmpty);
    expect(
      feed(WaveDetector(), [for (var i = 0; i < 14; i++) 0.3 + i * 0.03]),
      isEmpty,
    );
  });

  test('jitter smaller than the swing threshold is ignored', () {
    final jitter = [for (var i = 0; i < 20; i++) i.isEven ? 0.50 : 0.53];
    expect(feed(WaveDetector(), jitter), isEmpty);
  });

  test('a swinging fist is not a wave', () {
    final xs = [0.5, 0.65, 0.45, 0.65, 0.45];
    expect(feed(WaveDetector(), xs, openPalm: false), isEmpty);
  });

  test('swings too far apart in time do not add up', () {
    // Each swing takes ~1.1 s, so three never fit in the 2 s window.
    final xs = [
      0.5, 0.52, 0.54, 0.56, 0.58, 0.6, 0.62, 0.65, //
      0.62, 0.59, 0.56, 0.53, 0.5, 0.47, 0.45, //
      0.48, 0.51, 0.54, 0.57, 0.6, 0.63, 0.66,
    ];
    expect(feed(WaveDetector(), xs), isEmpty);
  });

  test('losing the hand resets the attempt', () {
    final xs = [0.5, 0.65, null, null, null, null, 0.45, 0.65];
    expect(feed(WaveDetector(), xs), isEmpty);
  });

  test('the detector resets after a wave', () {
    final detector = WaveDetector();
    expect(feed(detector, [0.5, 0.65, 0.45, 0.65]), [3]);
    expect(feed(detector, [0.65]), isEmpty);
  });
}
