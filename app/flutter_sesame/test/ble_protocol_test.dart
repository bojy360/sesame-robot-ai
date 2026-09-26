import 'dart:convert';

import 'package:flutter_sesame/ble/sesame_ble_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('encodes a control request and omits null fields', () {
    final bytes = SesameBle.encodeRequest(7, 'control', {
      'command': 'forward',
      'face': null,
    });
    expect(jsonDecode(utf8.decode(bytes)), {
      'v': 1,
      'id': 7,
      'op': 'control',
      'command': 'forward',
    });
    expect(bytes.length, lessThanOrEqualTo(180));
  });

  test('decodes an error response', () {
    final response = BleResponse(
      SesameBle.decode(
        utf8.encode('{"v":1,"id":7,"ok":false,"error":"unknown_face"}'),
      ),
    );
    expect(response.id, 7);
    expect(response.ok, isFalse);
    expect(BleProtocolException(response.error).toString(), '表情不存在');
  });

  test('parses a joints event in channel order and skips disabled outputs', () {
    final joints = SesameBle.jointsFromEvent(
      SesameBle.decode(
        utf8.encode(
          '{"v":1,"event":"joints","a":[135,45,45,135,0,180,-1,180]}',
        ),
      ),
    );
    expect(joints, {
      'R1': 135,
      'R2': 45,
      'L1': 45,
      'L2': 135,
      'R4': 0,
      'R3': 180,
      'L4': 180,
    });
    expect(SesameBle.jointsFromEvent({'v': 1, 'id': 3, 'ok': true}), isNull);
  });
}
