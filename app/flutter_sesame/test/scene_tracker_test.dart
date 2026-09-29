import 'package:flutter_sesame/vision/scene_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 9, 29, 20);
  DateTime at(int seconds) => t0.add(Duration(seconds: seconds));
  EyeObservation see(
    int seconds, {
    Map<String, double> labels = const {},
    String? gesture,
    double brightness = 0.5,
    double motion = 0,
  }) => EyeObservation(
    time: at(seconds),
    labels: labels,
    gesture: gesture,
    gestureScore: gesture == null ? 0 : 0.9,
    brightness: brightness,
    motion: motion,
  );

  test('a person counts after two frames and leaves after a grace period', () {
    final tracker = SceneTracker();
    expect(tracker.add(see(0, labels: {'person': 0.9})), isEmpty);
    final arrived = tracker.add(see(1, labels: {'person': 0.9}));
    expect(arrived.single.kind, SightKind.personArrived);
    expect(tracker.personPresent, isTrue);
    // A missed frame is not leaving.
    expect(tracker.add(see(5)), isEmpty);
    final left = tracker.add(see(130));
    expect(left.single.kind, SightKind.personLeft);
    expect(tracker.personPresent, isFalse);
  });

  test('sitting in front for 45 minutes triggers a reminder', () {
    final tracker = SceneTracker()
      ..add(see(0, labels: {'person': 0.9}))
      ..add(see(1, labels: {'person': 0.9}));
    final events = tracker.add(see(45 * 60 + 5, labels: {'person': 0.9}));
    expect(events.map((e) => e.kind), contains(SightKind.longPresence));
  });

  test('objects need two frames and a single false detection is ignored', () {
    final tracker = SceneTracker();
    expect(tracker.add(see(0, labels: {'cup': 0.8})), isEmpty);
    expect(tracker.add(see(1, labels: {'cup': 0.8})).single.text, '看到了杯子');
    expect(tracker.add(see(2, labels: {'cup': 0.8})), isEmpty);
    expect(tracker.add(see(3, labels: {'cell phone': 0.7})), isEmpty);
    expect(tracker.add(see(4)), isEmpty);
    expect(tracker.objects.keys, ['cup']);
  });

  test('a held gesture fires once, then cools down', () {
    final tracker = SceneTracker()..add(see(0, gesture: 'Thumb_Up'));
    final first = tracker.add(see(1, gesture: 'Thumb_Up'));
    expect(first.single.gesture, 'Thumb_Up');
    expect(tracker.add(see(2, gesture: 'Thumb_Up')), isEmpty);
    expect(tracker.add(see(12, gesture: 'Thumb_Up')), hasLength(1));
  });

  test('lights going off and on, and movement with nobody there', () {
    final tracker = SceneTracker()..add(see(0, brightness: 0.6));
    final off = [
      for (var i = 1; i < 8; i++) ...tracker.add(see(i, brightness: 0.02)),
    ];
    expect(off.map((e) => e.kind), contains(SightKind.lightsOff));
    final moved = tracker.add(see(20, brightness: 0.02, motion: 0.3));
    expect(moved.map((e) => e.kind), contains(SightKind.movement));
    expect(tracker.describe(at(20)), contains('光线很暗'));
  });
}
