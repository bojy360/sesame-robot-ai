import 'dart:math' as math;

import 'package:flutter_sesame/brain/persona.dart';
import 'package:flutter_sesame/memory/personality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the voice follows the strongest traits and the mood', () {
    final proud = Personality({'proud': 0.95, 'naughty': 0.9, 'curious': 0.1});
    final voice = voiceFor(proud, 'angry', random: math.Random(1));
    expect(voice.style, contains('傲娇'));
    expect(voice.style, contains('调皮'));
    expect(voice.style, contains('气鼓鼓'));
    expect(voice.examples, hasLength(4));
  });

  test('examples vary between calls', () {
    final personality = Personality();
    final seen = {
      for (var seed = 0; seed < 10; seed++)
        voiceFor(
          personality,
          'happy',
          random: math.Random(seed),
        ).examples.join(),
    };
    expect(seen.length, greaterThan(3));
  });
}
