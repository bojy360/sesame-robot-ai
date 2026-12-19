import 'dart:math' as math;

import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_sesame/brain/brain_motion.dart';
import 'package:flutter_sesame/brain/doodle.dart';
import 'package:flutter_sesame/brain/shallow_brain.dart';
import 'package:flutter_test/flutter_test.dart';

/// A connected robot whose running motion the test sets.
class _FakeRobot extends BleRobotController {
  String current = 'stop';
  bool canvas = false;
  final sent = <String>[];

  @override
  bool get supportsCanvas => canvas;

  @override
  bool get connected => true;

  @override
  Future<Map<String, dynamic>> status() async => {'currentCommand': current};

  @override
  Future<void> control({
    String? command,
    String? face,
    bool own = false,
  }) async {
    if (command != null) sent.add(command);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeRobot robot;
  late ShallowBrain brain;
  late BrainMotion motions;
  late DateTime now;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  setUp(() async {
    now = DateTime(2026, 10, 22, 10);
    robot = _FakeRobot();
    brain = ShallowBrain()..store.brainEnabled = true;
    motions = BrainMotion(
      ble: robot,
      brain: brain,
      clock: () => now,
      poll: const Duration(milliseconds: 1),
    );
    await motions.init();
    await motions.setEnabled(true);
  });

  tearDown(() {
    motions.dispose();
    brain.store.brainEnabled = false;
  });

  test('a new mood always moves, idle never', () {
    for (var seed = 0; seed < 20; seed++) {
      final random = math.Random(seed);
      expect(
        moodMotions['happy'],
        contains(
          motionForMood('happy', moodChanged: true, arousal: 0, random: random),
        ),
      );
      expect(
        motionForMood('idle', moodChanged: true, arousal: 1, random: random),
        isNull,
      );
    }
  });

  test('moves at once when the body is free', () async {
    expect(motions.request('wave'), isTrue);
    await settle();
    expect(robot.sent, ['wave']);
    expect(motions.running, 'wave');
  });

  test('waits for the owner, then moves once', () async {
    robot.lastMotionAt = now;
    expect(motions.request('dance'), isTrue);
    expect(motions.request('dance'), isFalse);
    await settle();
    expect(robot.sent, isEmpty);
    expect(motions.status, '等待跳舞');

    now = now.add(BrainMotion.ownerQuiet);
    await settle();
    expect(robot.sent, ['dance']);
  });

  test('waits while the robot runs another motion', () async {
    robot.current = 'forward';
    motions.request('cute');
    await settle();
    expect(robot.sent, isEmpty);

    robot.current = 'stop';
    await settle();
    expect(robot.sent, ['cute']);
  });

  test('a newer wish replaces the waiting one', () async {
    robot.current = 'dance';
    motions.request('wave');
    motions.request('shrug');
    robot.current = 'stop';
    await settle();
    expect(robot.sent, ['shrug']);
  });

  test('its own motions do not overlap', () async {
    motions.request('wave');
    await settle();
    expect(motions.request('wave'), isFalse);
    motions.request('bow');
    await settle();
    expect(robot.sent, ['wave']);

    // After the wave and the gap, the bow follows.
    now = now.add(const Duration(seconds: 30));
    await settle();
    expect(robot.sent, ['wave', 'bow']);

    // The same motion again is fine once the body is free.
    now = now.add(const Duration(seconds: 30));
    expect(motions.request('wave'), isTrue);
    await settle();
    expect(robot.sent, ['wave', 'bow', 'wave']);
  });

  test('gives up after waiting too long', () async {
    robot.current = 'forward';
    motions.request('dance');
    await settle();
    now = now.add(BrainMotion.expiry + const Duration(seconds: 1));
    await settle();
    robot.current = 'stop';
    await settle();
    expect(robot.sent, isEmpty);
    expect(motions.pending, isNull);
  });

  test('waits while the robot screen shows a picture', () async {
    robot.canvas = true;
    brain.store.setDoodle(
      Doodle(
        time: now,
        title: '',
        intent: '',
        caption: '',
        strokes: const [
          DoodleStroke(say: '', symbol: 'R', cells: [0]),
        ],
      ),
    );
    expect(motions.request('wave'), isTrue);
    await settle();
    expect(robot.sent, isEmpty);

    brain.store.hideDoodle();
    await settle();
    expect(robot.sent, ['wave']);
    brain.store.doodle = null;
  });

  test('does nothing when switched off', () async {
    await motions.setEnabled(false);
    expect(motions.request('wave'), isFalse);
    await settle();
    expect(robot.sent, isEmpty);
  });
}
