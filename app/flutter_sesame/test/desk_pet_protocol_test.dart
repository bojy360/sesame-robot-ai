import 'dart:convert';

import 'package:flutter_sesame/desk/desk_pet_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('messages carry the version and type', () {
    expect(jsonDecode(DeskPetProtocol.hello()), {'v': 1, 'type': 'hello'});
    expect(jsonDecode(DeskPetProtocol.brain('thinking', 'happy')), {
      'v': 1,
      'type': 'brain',
      'phase': 'thinking',
      'mood': 'happy',
    });
  });

  test('thought text is JSON-escaped', () {
    final message = DeskPetProtocol.thought('他说"你好"\n', 'love');
    expect(jsonDecode(message), {
      'v': 1,
      'type': 'thought',
      'text': '他说"你好"\n',
      'mood': 'love',
    });
  });
}
