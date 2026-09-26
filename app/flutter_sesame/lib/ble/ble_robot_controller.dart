import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import 'sesame_ble_protocol.dart';

/// Owns the BLE link to one Sesame robot and implements protocol v1
/// request/response on top of the command and event characteristics.
class BleRobotController extends ChangeNotifier {
  BluetoothDevice? _device;
  BluetoothCharacteristic? _command;
  Map<String, dynamic> _info = const {};
  StreamSubscription<BluetoothConnectionState>? _stateSubscription;
  final _pending = <int, Completer<BleResponse>>{};

  /// Live logical joint angles streamed by the firmware (`joints` event);
  /// `null` until the first event. Disabled outputs are left out.
  final jointAngles = ValueNotifier<Map<String, int>?>(null);
  int _nextId = 1;

  BluetoothDevice? get device => _device;
  bool get connected => _device != null && _command != null;
  Map<String, dynamic> get info => _info;
  String get deviceName {
    final name = _info['name'] as String?;
    if (name != null && name.isNotEmpty) return name;
    return _device == null ? '' : displayName(_device!);
  }

  static String displayName(BluetoothDevice device) {
    if (device.advName.isNotEmpty) return device.advName;
    if (device.platformName.isNotEmpty) return device.platformName;
    return 'Sesame 机器人';
  }

  /// Checks platform support, runtime permissions and the adapter state.
  Future<void> ensureReady() async {
    if (!await FlutterBluePlus.isSupported) {
      throw StateError('此设备不支持蓝牙 BLE');
    }
    if (Platform.isAndroid) {
      // Android 12+ needs "Nearby devices"; on older versions these report
      // granted and flutter_blue_plus requests location while scanning.
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();
      if (statuses.values.any((s) => s.isPermanentlyDenied)) {
        throw StateError('“附近设备”权限已被拒绝，请在系统设置中允许后重试');
      }
      if (statuses.values.any((s) => !s.isGranted && !s.isLimited)) {
        throw StateError('请允许“附近设备”权限后再扫描');
      }
      if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
        try {
          await FlutterBluePlus.turnOn();
        } catch (_) {
          // The user declined; reported below.
        }
      }
    }
    // iOS reports `unknown` until CoreBluetooth has initialized.
    final state = await FlutterBluePlus.adapterState
        .where(
          (s) =>
              s != BluetoothAdapterState.unknown &&
              s != BluetoothAdapterState.turningOn,
        )
        .first
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => FlutterBluePlus.adapterStateNow,
        );
    switch (state) {
      case BluetoothAdapterState.on:
        return;
      case BluetoothAdapterState.unauthorized:
        throw StateError('未授权使用蓝牙，请在系统设置中允许 Sesame 控制器使用蓝牙');
      default:
        throw StateError('请先开启手机蓝牙');
    }
  }

  Future<void> startScan() async {
    await ensureReady();
    if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
    await FlutterBluePlus.startScan(
      withServices: [SesameBle.serviceUuid],
      timeout: const Duration(seconds: 10),
    );
  }

  Future<void> stopScan() => FlutterBluePlus.stopScan();

  Future<void> connect(BluetoothDevice device) async {
    await disconnect();
    if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
    await device.connect(
      license: License.nonprofit,
      timeout: const Duration(seconds: 15),
    );
    try {
      if (Platform.isAndroid && device.mtuNow < SesameBle.minMtu) {
        await device.requestMtu(247);
      }
      if (device.mtuNow < SesameBle.minMtu) {
        throw StateError('蓝牙 MTU 过小（${device.mtuNow}），无法使用 Sesame 协议');
      }
      final services = await device.discoverServices();
      final service = services
          .where((s) => s.uuid == SesameBle.serviceUuid)
          .firstOrNull;
      if (service == null) {
        throw StateError('未找到 Sesame 控制服务，请确认机器人已烧录支持 BLE 的固件');
      }
      BluetoothCharacteristic find(Guid uuid) =>
          service.characteristics.firstWhere(
            (c) => c.uuid == uuid,
            orElse: () => throw StateError('固件缺少特征 $uuid，请更新固件'),
          );
      final command = find(SesameBle.commandUuid);
      final event = find(SesameBle.eventUuid);
      final infoCharacteristic = find(SesameBle.infoUuid);

      final info = SesameBle.decode(await infoCharacteristic.read());
      if (info['v'] != SesameBle.protocolVersion) {
        throw StateError(
          '协议版本不兼容：机器人 v${info['v']}，App v${SesameBle.protocolVersion}',
        );
      }

      final eventSubscription = event.onValueReceived.listen(_onEvent);
      device.cancelWhenDisconnected(eventSubscription);
      await event.setNotifyValue(true);

      _stateSubscription = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) _clear();
      });
      _device = device;
      _command = command;
      _info = info;
      notifyListeners();
    } catch (_) {
      await device.disconnect();
      rethrow;
    }
  }

  void _onEvent(List<int> value) {
    final BleResponse response;
    try {
      response = BleResponse(SesameBle.decode(value));
    } on FormatException {
      return;
    }
    final id = response.id;
    if (id != null) {
      _pending.remove(id)?.complete(response);
    } else {
      final joints = SesameBle.jointsFromEvent(response.data);
      if (joints != null) jointAngles.value = joints;
    }
  }

  /// Sends one request and waits for its response notification.
  Future<BleResponse> request(
    String op, [
    Map<String, Object?> fields = const {},
  ]) async {
    final command = _command;
    if (command == null) throw StateError('蓝牙机器人未连接');
    final id = _nextId;
    _nextId = _nextId >= 0x7fffffff ? 1 : _nextId + 1;
    final completer = Completer<BleResponse>();
    _pending[id] = completer;
    try {
      await command.write(SesameBle.encodeRequest(id, op, fields));
      final response = await completer.future.timeout(
        const Duration(seconds: 3),
      );
      if (!response.ok) throw BleProtocolException(response.error);
      return response;
    } on TimeoutException {
      throw StateError('机器人未响应');
    } finally {
      _pending.remove(id);
    }
  }

  /// Same semantics as HTTP `POST /api/command`.
  Future<void> control({String? command, String? face}) =>
      request('control', {'command': command, 'face': face});

  Future<Map<String, dynamic>> status() async => (await request('status')).data;

  /// Electrical self-test: PCA9685 link plus per-channel register readback.
  /// Returns `null` for every joint when the driver itself failed.
  Future<ServoSelfTestReport> selfTest() async {
    final data = (await request('selftest')).data;
    final joints = (data['joints'] as Map<String, dynamic>? ?? const {}).map(
      (joint, value) => MapEntry(joint, value == 1),
    );
    return ServoSelfTestReport(
      driverOk: data['driver'] == true,
      channelOk: joints,
    );
  }

  /// Swings one joint briefly so the user can confirm it moves.
  Future<void> wiggle(String joint) => request('wiggle', {'joint': joint});

  Future<void> disconnect() async {
    final device = _device;
    _clear();
    await device?.disconnect();
  }

  void _clear() {
    final wasConnected = _device != null;
    _stateSubscription?.cancel();
    _stateSubscription = null;
    _device = null;
    _command = null;
    _info = const {};
    jointAngles.value = null;
    for (final completer in _pending.values) {
      completer.completeError(StateError('蓝牙连接已断开'));
    }
    _pending.clear();
    if (wasConnected) notifyListeners();
  }

  @override
  void dispose() {
    _device?.disconnect();
    _clear();
    jointAngles.dispose();
    super.dispose();
  }
}
