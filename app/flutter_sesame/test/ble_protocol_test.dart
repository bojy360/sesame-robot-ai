import 'dart:convert';
import 'dart:typed_data';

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

  test('parses Wi-Fi status and explains failures', () {
    final status = WifiStatus.fromJson(
      SesameBle.decode(
        utf8.encode(
          '{"v":1,"event":"wifi.status","state":"failed","ssid":"我的家 \\"5G\\"",'
          '"ip":"","rssi":0,"reason":15}',
        ),
      ),
    );
    expect(status.state, WifiState.failed);
    expect(status.ssid, '我的家 "5G"');
    expect(status.label, contains('密码错误'));
    expect(WifiStatus.reasonText(201), contains('2.4 GHz'));
    final network = WifiNetwork.fromJson({
      'ssid': 'Lab',
      'rssi': -48,
      'secure': false,
    });
    expect(network.secure, isFalse);
  });

  test('encodes Wi-Fi credentials with JSON escapes', () {
    final bytes = SesameBle.encodeRequest(3, 'wifi.connect', {
      'ssid': 'Home',
      'password': r'pa"ss\word',
    });
    expect(jsonDecode(utf8.decode(bytes))['password'], r'pa"ss\word');
  });

  test('splits a notice bitmap into requests that fit one packet', () {
    final bitmap = Uint8List.fromList(List.generate(1024, (i) => i & 0xff));
    final chunks = SesameBle.noticeChunks(bitmap);
    final joined = <int>[];
    for (final chunk in chunks) {
      expect(chunk['at'], joined.length);
      joined.addAll(base64Decode(chunk['data']! as String));
      final bytes = SesameBle.encodeRequest(0x7fffffff, 'notice', chunk);
      expect(bytes.length, lessThanOrEqualTo(180));
    }
    expect(joined, bitmap);
    expect(() => SesameBle.noticeChunks(Uint8List(10)), throwsArgumentError);
  });
}
