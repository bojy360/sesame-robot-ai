import 'dart:convert';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../robot_pose.dart';

/// Sesame BLE protocol v1. See docs/ble-protocol.md in the repository root.
class SesameBle {
  SesameBle._();

  static const protocolVersion = 1;

  /// Requests and responses must fit in one ATT PDU (MTU - 3 bytes).
  static const minMtu = 185;

  static final serviceUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310001');
  static final commandUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310002');
  static final eventUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310003');
  static final infoUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310004');

  static List<int> encodeRequest(
    int id,
    String op, [
    Map<String, Object?> fields = const {},
  ]) => utf8.encode(
    jsonEncode({
      'v': protocolVersion,
      'id': id,
      'op': op,
      for (final entry in fields.entries)
        if (entry.value != null) entry.key: entry.value,
    }),
  );

  static Map<String, dynamic> decode(List<int> value) {
    final decoded = jsonDecode(utf8.decode(value));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('BLE payload is not a JSON object');
    }
    return decoded;
  }

  /// Parses a `joints` event: `a` lists logical angles in channel order
  /// (R1 R2 L1 L2 R4 R3 L3 L4), with -1 for a disabled output (omitted).
  static Map<String, int>? jointsFromEvent(Map<String, dynamic> data) {
    final values = data['a'];
    if (data['event'] != 'joints' ||
        values is! List ||
        values.length != robotJoints.length) {
      return null;
    }
    return {
      for (var i = 0; i < values.length; i++)
        if (values[i] is int && values[i] >= 0 && values[i] <= 180)
          robotJoints[i]: values[i] as int,
    };
  }

  static String errorMessage(String? code) => switch (code) {
    'bad_request' => '请求格式无效',
    'unsupported_op' => '固件不支持该操作',
    'unknown_command' => '命令无法识别',
    'unknown_face' => '表情不存在',
    'display_unavailable' => '显示器不可用',
    'busy' => '机器人忙，请稍后重试',
    'unknown_joint' => '关节名称无效',
    'driver_unavailable' => '舵机驱动板未就绪',
    _ => '未知错误：$code',
  };
}

class BleResponse {
  BleResponse(this.data);

  final Map<String, dynamic> data;

  /// Responses echo the request id; events (`event` field) have none.
  int? get id => data['id'] as int?;
  bool get ok => data['ok'] == true;
  String? get error => data['error'] as String?;
}

class BleProtocolException implements Exception {
  BleProtocolException(this.code);

  final String? code;

  @override
  String toString() => SesameBle.errorMessage(code);
}

class ServoSelfTestReport {
  const ServoSelfTestReport({required this.driverOk, required this.channelOk});

  final bool driverOk;

  /// Joint name (R1 ... L4) to register readback result.
  final Map<String, bool> channelOk;
}
