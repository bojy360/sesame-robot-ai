import 'dart:io';

import 'package:flutter_sesame/face_library.dart';
import 'package:flutter_sesame/robot_pose.dart';
import 'package:flutter_sesame/rps/rps_game.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps MediaPipe gestures to hands', () {
    expect(RpsHand.fromGesture('Closed_Fist'), RpsHand.rock);
    expect(RpsHand.fromGesture('Victory'), RpsHand.scissors);
    expect(RpsHand.fromGesture('Open_Palm'), RpsHand.paper);
    for (final other in ['None', 'Thumb_Up', 'Pointing_Up', 'ILoveYou', '']) {
      expect(RpsHand.fromGesture(other), isNull, reason: other);
    }
  });

  test('judges every pairing', () {
    const r = RpsHand.rock, s = RpsHand.scissors, p = RpsHand.paper;
    expect(RpsOutcome.judge(r, s), RpsOutcome.playerWins);
    expect(RpsOutcome.judge(s, p), RpsOutcome.playerWins);
    expect(RpsOutcome.judge(p, r), RpsOutcome.playerWins);
    expect(RpsOutcome.judge(s, r), RpsOutcome.robotWins);
    expect(RpsOutcome.judge(p, s), RpsOutcome.robotWins);
    expect(RpsOutcome.judge(r, p), RpsOutcome.robotWins);
    for (final hand in RpsHand.values) {
      expect(RpsOutcome.judge(hand, hand), RpsOutcome.draw);
    }
  });

  test('stabilizer needs consecutive identical frames', () {
    final stabilizer = HandStabilizer(frames: 3);
    expect(stabilizer.add(RpsHand.rock), isNull);
    expect(stabilizer.add(RpsHand.rock), isNull);
    expect(stabilizer.add(RpsHand.paper), isNull);
    expect(stabilizer.add(RpsHand.paper), isNull);
    expect(stabilizer.add(null), isNull);
    expect(stabilizer.add(RpsHand.paper), isNull);
    expect(stabilizer.add(RpsHand.paper), isNull);
    expect(stabilizer.add(RpsHand.paper), RpsHand.paper);
    stabilizer.reset();
    expect(stabilizer.add(RpsHand.paper), isNull);
  });

  test('reactions use firmware motions and faces', () {
    for (final outcome in RpsOutcome.values) {
      final reaction = robotReaction(outcome);
      final command = reaction.command;
      if (command != null) {
        expect(robotLabel(command), isNot(command), reason: command);
      }
      expect(pickerFaces, contains(reaction.face));
    }
    expect(pickerFaces, containsAll(['thinking', 'confused']));
  });

  test('every hand has a firmware face', () {
    final library = FaceLibrary.parse(
      File(FaceLibrary.asset).readAsStringSync(),
    );
    for (final hand in RpsHand.values) {
      expect(library.faces, contains(hand.face), reason: hand.name);
    }
  });
}
