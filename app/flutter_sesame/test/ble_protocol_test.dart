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

  test('splits canvas cells into hex requests that fit one packet', () {
    final chunks = SesameBle.canvasChunks(
      0xffe53935,
      List.generate(256, (i) => i),
    );
    expect(chunks, hasLength(5));
    expect(chunks.first['rgb'], 0xe53935);
    expect((chunks.first['p'] as String).substring(0, 8), '00010203');
    expect(chunks.last['p'], endsWith('feff'));
    for (final chunk in chunks) {
      final bytes = SesameBle.encodeRequest(0x7fffffff, 'canvas', chunk);
      expect(bytes.length, lessThanOrEqualTo(180));
    }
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

  test('locates the camera on the robot or on an ESP32-CAM module', () {
    WifiStatus parse(String json) =>
        WifiStatus.fromJson(SesameBle.decode(utf8.encode(json)));
    const robot =
        '"state":"connected","ssid":"Lab","ip":"192.168.1.23","rssi":-50,'
        '"reason":0';
    final local = parse('{"v":1,"event":"wifi.status",$robot}');
    expect(local.cameraIp, isNull);
    expect(local.cameraHost, '192.168.1.23');

    final module = parse(
      '{"v":1,"event":"wifi.status",$robot,"camIp":"192.168.1.40",'
      '"camLink":true,"camWifi":"connected","camRssi":-61}',
    );
    expect(module.cameraHost, '192.168.1.40');
    expect(module.cameraLink, isTrue);
    expect(module.cameraWifi, WifiState.connected);
    expect(module.cameraRssi, -61);
    expect(local.cameraLink, isFalse);

    final offline = parse('{"v":1,"event":"wifi.status",$robot,"camIp":""}');
    expect(offline.cameraHost, isNull);
    expect(offline.cameraUnavailableReason, '摄像头模块未上线');

    final unprovisioned = parse(
      '{"v":1,"event":"wifi.status","state":"unconfigured","ssid":"",'
      '"ip":"","rssi":0,"reason":0}',
    );
    expect(unprovisioned.cameraHost, isNull);
    expect(unprovisioned.cameraUnavailableReason, contains('请先配网'));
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

  test('face style wire names round-trip', () {
    for (final style in FaceStyle.values) {
      expect(FaceStyle.parse(style.wire), style);
    }
    expect(FaceStyle.parse('neon'), isNull);
    expect(FaceStyle.parse(null), isNull);
    expect(
      SesameBle.decode(
        SesameBle.encodeRequest(3, 'face.style', {'style': 'color'}),
      ),
      {'v': 1, 'id': 3, 'op': 'face.style', 'style': 'color'},
    );
  });

  test('parses a battery event from the firmware', () {
    // Byte-for-byte what FormatPowerFields writes, with the largest values.
    const event =
        '{"v":1,"event":"battery","bat":true,"pct":100,"mv":65535,'
        '"ma":-32768,"usb":false,"charge":"taper","level":"critical",'
        '"fault":65535,"stale":false}';
    expect(event.length, lessThanOrEqualTo(180));
    final status = BatteryStatus.fromJson(SesameBle.decode(utf8.encode(event)));
    expect(status.present, isTrue);
    expect(status.milliamps, -32768);
    expect(status.charge, ChargeState.taper);
    expect(status.charge.charging, isTrue);
    expect(status.level, BatteryLevel.critical);
    expect(status.label, '电量过低');
    expect(status.currentLabel, '放出 32768 mA');
  });

  test('labels battery states', () {
    BatteryStatus parse(Map<String, Object> fields) =>
        BatteryStatus.fromJson({'v': 1, 'event': 'battery', ...fields});
    expect(
      parse({'bat': true, 'pct': 76, 'charge': 'fast', 'level': 'ok'}).label,
      '充电中 76%',
    );
    expect(parse({'bat': true, 'pct': 76, 'charge': 'none'}).label, '76%');
    expect(parse({'bat': true, 'pct': 100, 'charge': 'done'}).label, '已充满');
    expect(parse({'bat': false, 'usb': true}).label, '无电池 · USB 供电');
    expect(parse({'bat': true, 'pct': 50, 'stale': true}).label, '读取失败');
    // Unknown values from newer firmware fall back instead of throwing.
    final future = parse({
      'bat': true,
      'pct': 150,
      'charge': 'x',
      'level': 'y',
    });
    expect(future.percent, 100);
    expect(future.charge, ChargeState.none);
    expect(future.level, BatteryLevel.ok);
    expect(SesameBle.errorMessage('battery_low'), '电量过低，请先充电');
  });
}
