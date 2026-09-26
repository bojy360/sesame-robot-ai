import 'dart:io';

import 'package:flutter_sesame/motion_library.dart';
import 'package:flutter_sesame/robot_pose.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final library = MotionLibrary.parse(
    File('assets/motions/motions.json').readAsStringSync(),
  );

  test('contains every firmware motion with a label', () {
    expect(library.motions.keys, [
      'stand', 'rest', 'forward', 'backward', 'left', 'right', 'wave', //
      'dance', 'swim', 'point', 'pushup', 'bow', 'cute', 'freaky', 'worm',
      'shake', 'shrug', 'dead', 'crab',
    ]);
    for (final name in library.motions.keys) {
      expect(robotLabel(name), isNot(name), reason: '$name has no label');
    }
  });

  test('stand ends in the firmware stand pose', () {
    final stand = library.motions['stand']!;
    expect(
      {for (final (_, joint, angle) in stand.servo) joint: angle},
      {for (final entry in standPose.entries) entry.key: entry.value},
    );
  });

  test('events are time ordered and within the motion', () {
    for (final motion in library.motions.values) {
      var last = 0;
      for (final (time, joint, angle) in motion.servo) {
        expect(time, greaterThanOrEqualTo(last));
        expect(time, lessThanOrEqualTo(motion.durationMs));
        expect(robotJoints, contains(joint));
        expect(angle, inInclusiveRange(-1, 180));
        last = time;
      }
    }
  });
}
