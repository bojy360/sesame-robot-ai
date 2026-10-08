import 'dart:convert';
import 'dart:typed_data';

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

  test('notice carries the OLED bitmap as base64', () {
    final bitmap = Uint8List(1024)..[0] = 0x80;
    final message =
        jsonDecode(
              DeskPetProtocol.notice(
                title: '张三',
                text: '晚上吃啥',
                bitmap: bitmap,
                wave: true,
              ),
            )
            as Map<String, dynamic>;
    expect(message['type'], 'notice');
    expect(message['title'], '张三');
    expect(message['text'], '晚上吃啥');
    expect(message['wave'], true);
    expect(base64Decode(message['bitmap'] as String), bitmap);
  });
}
