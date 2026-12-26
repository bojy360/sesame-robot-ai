import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../robot_pose.dart';

/// The robot screen's face set (`face.style`): the 128x64 bitmaps, or the
/// animated colour faces of the 240x240 TFT.
enum FaceStyle {
  classic('classic', '经典'),
  color('color', '彩色');

  const FaceStyle(this.wire, this.label);

  final String wire;
  final String label;

  static FaceStyle? parse(Object? value) =>
      values.where((style) => style.wire == value).firstOrNull;
}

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
  static final otaDataUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310005');

  /// Wi-Fi provisioning service; every access needs an encrypted,
  /// passkey-authenticated (bonded) link.
  static final wifiServiceUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310010');
  static final wifiRequestUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310011');
  static final wifiEventUuid = Guid('d9f8b3f0-2c1a-4d4e-9a40-17c3e5310012');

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

  /// Size of the OLED notice bitmap (128x64, one bit per pixel).
  static const noticeBitmapBytes = 1024;

  /// Bitmap bytes per `notice` request: 90 bytes are 120 base64 characters,
  /// which keeps the largest request at 177 bytes.
  static const noticeChunkBytes = 90;

  /// Splits a notice bitmap into `notice` request fields (`at`, `data`).
  static List<Map<String, Object>> noticeChunks(Uint8List bitmap) {
    if (bitmap.length != noticeBitmapBytes) {
      throw ArgumentError.value(bitmap.length, 'bitmap', '必须为 1024 字节');
    }
    return [
      for (var at = 0; at < bitmap.length; at += noticeChunkBytes)
        {
          'at': at,
          'data': base64Encode(
            bitmap.sublist(at, min(at + noticeChunkBytes, bitmap.length)),
          ),
        },
    ];
  }

  /// Cells per `canvas` request: two hex digits each keeps the largest
  /// request under 180 bytes.
  static const canvasChunkCells = 56;

  /// Splits painting [cells] (`y * 16 + x`) with [rgb] into `canvas`
  /// request fields (`rgb`, `p`).
  static List<Map<String, Object>> canvasChunks(int rgb, List<int> cells) => [
    for (var at = 0; at < cells.length; at += canvasChunkCells)
      {
        'rgb': rgb & 0xffffff,
        'p': cells
            .sublist(at, min(at + canvasChunkCells, cells.length))
            .map((c) => c.toRadixString(16).padLeft(2, '0'))
            .join(),
      },
  ];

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
    'driver_unavailable' => '舵机驱动未就绪',
    'camera_offline' => '摄像头模块未上线',
    'battery_low' => '电量过低，请先充电',
    'battery_unavailable' => '这块主板没有电量芯片',
    'ota_failed' => '固件写入失败',
    'crc_mismatch' => '固件校验失败',
    'size_mismatch' => '固件传输不完整',
    'invalid_credentials' => 'Wi-Fi 名称或密码格式不正确（密码需 8–63 位，开放网络留空）',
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

enum WifiState {
  unconfigured,
  connecting,
  connected,
  disconnected,
  failed,
  unknown,
}

/// Robot Wi-Fi station status from `wifi.status` responses and events.
class WifiStatus {
  WifiStatus.fromJson(Map<String, dynamic> data)
    : state = WifiState.values.firstWhere(
        (s) => s.name == data['state'],
        orElse: () => WifiState.unknown,
      ),
      ssid = data['ssid'] as String? ?? '',
      ip = data['ip'] as String? ?? '',
      rssi = data['rssi'] as int? ?? 0,
      reason = data['reason'] as int? ?? 0,
      cameraIp = data['camIp'] as String?,
      cameraLink = data['camLink'] as bool? ?? false,
      cameraWifi = WifiState.values.firstWhere(
        (s) => s.name == data['camWifi'],
        orElse: () => WifiState.unknown,
      ),
      cameraRssi = data['camRssi'] as int? ?? 0;

  final WifiState state;
  final String ssid;
  final String ip;
  final int rssi;

  /// Last ESP-IDF `wifi_err_reason_t`, 0 if none.
  final int reason;

  /// Address of the separate ESP32-CAM camera module; null when the camera
  /// is wired to the robot itself, empty while the module is offline.
  final String? cameraIp;

  /// Whether the robot hears the ESP32-CAM module over its ESP-NOW link.
  final bool cameraLink;

  /// The module's own Wi-Fi state, as last reported over the link.
  final WifiState cameraWifi;
  final int cameraRssi;

  /// Host serving `/capture` and `:81/stream`, or null when unreachable.
  String? get cameraHost {
    final camera = cameraIp;
    if (camera != null) return camera.isEmpty ? null : camera;
    return state == WifiState.connected && ip.isNotEmpty ? ip : null;
  }

  /// Why [cameraHost] is null.
  String get cameraUnavailableReason =>
      cameraIp != null ? '摄像头模块未上线' : '机器人未联网，请先配网';

  String get label => switch (state) {
    WifiState.unconfigured => '未配网',
    WifiState.connecting => '正在连接 $ssid…',
    WifiState.connected => '已连接 $ssid',
    WifiState.disconnected => '$ssid 已断开，正在自动重连',
    WifiState.failed => '无法连接 $ssid：${reasonText(reason)}',
    WifiState.unknown => '状态未知',
  };

  /// Explains an ESP-IDF disconnect reason to the user.
  static String reasonText(int reason) => switch (reason) {
    2 || 15 || 202 || 204 => '密码错误',
    201 => '找不到该网络（需 2.4 GHz，且在信号范围内）',
    210 || 211 => '网络加密方式不兼容',
    212 => '信号太弱',
    203 => '路由器拒绝连接',
    200 => '信号丢失',
    0 => '未知原因',
    _ => '错误码 $reason',
  };
}

/// A network found by `wifi.scan` (`wifi.ap` events).
class WifiNetwork {
  WifiNetwork.fromJson(Map<String, dynamic> data)
    : ssid = data['ssid'] as String? ?? '',
      rssi = data['rssi'] as int? ?? -100,
      secure = data['secure'] as bool? ?? true;

  final String ssid;
  final int rssi;
  final bool secure;
}

/// Charger state from the `battery` event (BQ25798 CHG_STAT).
enum ChargeState {
  none('none', '未充电'),
  pre('pre', '预充中'),
  fast('fast', '充电中'),
  taper('taper', '即将充满'),
  done('done', '已充满');

  const ChargeState(this.wire, this.label);

  final String wire;
  final String label;

  bool get charging => this == pre || this == fast || this == taper;

  static ChargeState parse(Object? value) =>
      values.where((state) => state.wire == value).firstOrNull ?? none;
}

/// `low` is a warning; at `critical` the robot has turned its servos off and
/// refuses motion (`battery_low`) until the battery has been charged.
enum BatteryLevel {
  ok,
  low,
  critical;

  static BatteryLevel parse(Object? value) =>
      values.where((level) => level.name == value).firstOrNull ?? ok;
}

/// Battery and charger readings from the `battery` operation and event.
class BatteryStatus {
  BatteryStatus.fromJson(Map<String, dynamic> data)
    : present = data['bat'] == true,
      percent = ((data['pct'] as num?)?.toInt() ?? 0).clamp(0, 100),
      millivolts = (data['mv'] as num?)?.toInt() ?? 0,
      milliamps = (data['ma'] as num?)?.toInt() ?? 0,
      usb = data['usb'] == true,
      charge = ChargeState.parse(data['charge']),
      level = BatteryLevel.parse(data['level']),
      faults = (data['fault'] as num?)?.toInt() ?? 0,
      stale = data['stale'] == true;

  /// Whether a battery is connected.
  final bool present;

  /// Estimated charge, 0 without a battery.
  final int percent;
  final int millivolts;

  /// Positive while charging, negative while the battery supplies the robot.
  final int milliamps;

  /// Whether USB-C input power is good.
  final bool usb;
  final ChargeState charge;
  final BatteryLevel level;

  /// Charger fault flags; non-zero needs attention (see the datasheet).
  final int faults;

  /// The robot could not read its charger recently; values are old.
  final bool stale;

  /// Short status for a list subtitle or tooltip.
  String get label {
    if (stale) return '读取失败';
    if (!present) return usb ? '无电池 · USB 供电' : '未接电池';
    if (level == BatteryLevel.critical) return '电量过低';
    if (charge.charging) return '${charge.label} $percent%';
    if (charge == ChargeState.done) return '已充满';
    return '$percent%';
  }

  String get voltageLabel => '${(millivolts / 1000).toStringAsFixed(2)} V';

  String get currentLabel {
    if (milliamps == 0) return '0 mA';
    final direction = milliamps > 0 ? '充入' : '放出';
    return '$direction ${milliamps.abs()} mA';
  }
}
