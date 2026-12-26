import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/app_database.dart';
import 'sesame_ble_protocol.dart';

/// Owns the BLE link to one Sesame robot and implements protocol v1
/// request/response on top of the command and event characteristics.
class BleRobotController extends ChangeNotifier {
  static const lastDeviceKey = 'ble_last_device_id';

  BluetoothDevice? _device;
  BluetoothCharacteristic? _command;
  BluetoothCharacteristic? _otaData;
  Map<String, dynamic> _info = const {};
  StreamSubscription<BluetoothConnectionState>? _stateSubscription;
  final _pending = <int, Completer<BleResponse>>{};
  bool _manualDisconnect = false;
  bool _autoConnecting = false;
  bool _connecting = false;
  bool _disposed = false;
  Timer? _reconnectTimer;
  StreamSubscription<List<ScanResult>>? _autoScanSubscription;

  /// Live logical joint angles streamed by the firmware (`joints` event);
  /// `null` until the first event. Disabled outputs are left out.
  final jointAngles = ValueNotifier<Map<String, int>?>(null);

  // Wi-Fi provisioning service (optional; needs a paired, encrypted link).
  BluetoothCharacteristic? _wifiRequest;
  BluetoothCharacteristic? _wifiEvent;
  bool _wifiUnlocked = false;
  final _scanResults = <WifiNetwork>[];
  Completer<List<WifiNetwork>>? _scanCompleter;

  /// Latest robot Wi-Fi status once the provisioning link is unlocked.
  final wifiStatus = ValueNotifier<WifiStatus?>(null);

  bool get supportsWifi => _wifiRequest != null && _wifiEvent != null;

  /// Whether the firmware can show notice bitmaps (`notice` capability).
  bool get supportsNotice =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('notice');

  /// Whether the robot's screen can mirror the 16x16 pixel drawings
  /// (`canvas` capability).
  bool get supportsCanvas =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('canvas');

  /// Whether the robot's TFT can switch to colour faces (`faceStyle`
  /// capability).
  bool get supportsFaceStyle =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('faceStyle');

  /// Whether the robot's TFT can show the live camera scene (`camScreen`
  /// capability).
  bool get supportsCameraScreen =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('camScreen');

  /// Whether the robot's screen is currently showing the camera feed.
  final cameraScreen = ValueNotifier<bool>(false);

  /// Whether the firmware supports on-device autonomous roam mode (`roam`).
  bool get supportsRoam =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('roam');

  /// Whether the colour-screen firmware supports syncing the offline pixel art
  /// gallery (`art` capability).
  bool get supportsArt =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('art');

  /// Whether the firmware supports the persistent desk-clock face and
  /// `time.sync` (`clock` capability).
  bool get supportsClock =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('clock');

  /// Whether the firmware supports offline BLE OTA updates (`ota` capability
  /// and binary data characteristic `0005`).
  bool get supportsOta =>
      _otaData != null &&
      (_info['caps'] as List<dynamic>? ?? const []).contains('ota');

  /// Current firmware version reported in BLE Info (`fw` field).
  String? get firmwareVersion => _info['fw'] as String?;

  /// Maximum payload bytes per OTA binary packet (excluding the 4-byte offset
  /// header and 3-byte ATT header).
  int get otaMaxChunkBytes {
    final mtu = _device?.mtuNow ?? SesameBle.minMtu;
    return max(20, min(512, mtu - 3 - 4));
  }

  /// Whether the robot is currently in autonomous roam mode.
  final roam = ValueNotifier<bool>(false);

  /// Battery and charger readings (`battery` event); `null` until the first
  /// event, and always on boards without a charger.
  final battery = ValueNotifier<BatteryStatus?>(null);

  /// Whether the board reports its battery (`battery` capability).
  bool get supportsBattery =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('battery');

  /// Face set on the robot's screen; `null` until read.
  final faceStyle = ValueNotifier<FaceStyle?>(null);

  /// Whether the firmware drives a camera gimbal (`gimbal` capability).
  bool get supportsGimbal =>
      (_info['caps'] as List<dynamic>? ?? const []).contains('gimbal');
  bool get wifiUnlocked => _wifiUnlocked;
  int _nextId = 1;

  BluetoothDevice? get device => _device;
  bool get connected => _device != null && _command != null;
  bool get autoConnecting => _autoConnecting || _connecting;
  bool get manualDisconnect => _manualDisconnect;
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
        throw StateError('未授权使用蓝牙，请在系统设置中允许小蛛机器人使用蓝牙');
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
    _connecting = true;
    cancelAutoConnect();
    _manualDisconnect = false;
    try {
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
        final services = await device.discoverServices();
        if (!Platform.isAndroid && device.mtuNow < SesameBle.minMtu) {
          // iOS CoreBluetooth negotiates ATT MTU asynchronously after connect
          // and service discovery; wait briefly for the updated MTU.
          await device.mtu
              .where((m) => m >= SesameBle.minMtu)
              .first
              .timeout(
                const Duration(seconds: 3),
                onTimeout: () => device.mtuNow,
              );
        }
        if (device.mtuNow < SesameBle.minMtu) {
          throw StateError('蓝牙 MTU 过小（${device.mtuNow}），无法使用 Sesame 协议');
        }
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
        final otaData = service.characteristics
            .where((c) => c.uuid == SesameBle.otaDataUuid)
            .firstOrNull;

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
          if (state == BluetoothConnectionState.disconnected) {
            _clear();
            _scheduleReconnect();
          }
        });
        final wifiService = services
            .where((s) => s.uuid == SesameBle.wifiServiceUuid)
            .firstOrNull;
        _wifiRequest = wifiService?.characteristics
            .where((c) => c.uuid == SesameBle.wifiRequestUuid)
            .firstOrNull;
        _wifiEvent = wifiService?.characteristics
            .where((c) => c.uuid == SesameBle.wifiEventUuid)
            .firstOrNull;
        _device = device;
        _command = command;
        _otaData = otaData;
        _info = info;
        unawaited(
          AppDatabase.shared
              .setSetting(lastDeviceKey, device.remoteId.str)
              .catchError((_) {}),
        );
        notifyListeners();
      } catch (_) {
        await device.disconnect();
        rethrow;
      }
    } finally {
      _connecting = false;
      if (!_disposed) notifyListeners();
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
      switch (response.data['event']) {
        case 'joints':
          final joints = SesameBle.jointsFromEvent(response.data);
          if (joints != null) jointAngles.value = joints;
        case 'battery':
          battery.value = BatteryStatus.fromJson(response.data);
      }
    }
  }

  /// Sends one request and waits for its response notification.
  Future<BleResponse> request(
    String op, [
    Map<String, Object?> fields = const {},
  ]) {
    final command = _command;
    if (command == null) throw StateError('蓝牙机器人未连接');
    return _send(command, op, fields);
  }

  Future<BleResponse> _send(
    BluetoothCharacteristic channel,
    String op,
    Map<String, Object?> fields, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final id = _nextId;
    _nextId = _nextId >= 0x7fffffff ? 1 : _nextId + 1;
    final completer = Completer<BleResponse>();
    _pending[id] = completer;
    try {
      // Wi-Fi credentials may exceed one ATT packet; allow a long write.
      await channel.write(
        SesameBle.encodeRequest(id, op, fields),
        allowLongWrite: channel == _wifiRequest,
      );
      final response = await completer.future.timeout(timeout);
      if (!response.ok) throw BleProtocolException(response.error);
      return response;
    } on TimeoutException {
      throw StateError('机器人未响应');
    } finally {
      _pending.remove(id);
    }
  }

  /// When a motion was last sent by anything but the shallow brain's own
  /// will (buttons, gestures, games, notices, servo tests), so the brain
  /// waits its turn (see `BrainMotion`).
  DateTime? lastMotionAt;

  /// Same semantics as HTTP `POST /api/command`. [own] marks the shallow
  /// brain's own motions, which do not count in [lastMotionAt].
  Future<void> control({
    String? command,
    String? face,
    bool own = false,
  }) async {
    if (command != null && !own) lastMotionAt = DateTime.now();
    await request('control', {'command': command, 'face': face});
    if (command != null) roam.value = false;
  }

  Future<Map<String, dynamic>> status() async => (await request('status')).data;

  /// Reads the battery now; the robot also pushes `battery` events.
  Future<BatteryStatus> refreshBattery() async =>
      battery.value = BatteryStatus.fromJson((await request('battery')).data);

  /// Checks the firmware's servo driver and leg channels.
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

  /// Shows a 128x64 notice bitmap on the robot's screen for [duration],
  /// then the robot returns to its idle face. [command] is a motion played
  /// meanwhile; the robot skips it while another motion is running.
  Future<void> showNotice(
    Uint8List bitmap, {
    String? command,
    Duration duration = const Duration(seconds: 10),
  }) async {
    if (command != null) lastMotionAt = DateTime.now();
    for (final chunk in SesameBle.noticeChunks(bitmap)) {
      await request('notice', chunk);
    }
    await request('notice.show', {
      'ms': duration.inMilliseconds,
      'command': command,
    });
  }

  /// Reads the robot's face set.
  Future<FaceStyle?> refreshFaceStyle() async {
    final data = (await request('face.style')).data;
    return faceStyle.value = FaceStyle.parse(data['faceStyle']);
  }

  /// Switches the robot's face set; the robot remembers it.
  Future<void> setFaceStyle(FaceStyle style) async {
    final data = (await request('face.style', {'style': style.wire})).data;
    faceStyle.value = FaceStyle.parse(data['faceStyle']) ?? style;
  }

  /// Reads whether the robot's screen is currently showing the camera feed.
  Future<bool> refreshCameraScreen() async {
    final data = (await request('cam.screen')).data;
    return cameraScreen.value = data['on'] == true;
  }

  /// Turns camera-to-screen mirroring on or off on the robot's TFT.
  Future<bool> setCameraScreen(bool on) async {
    final data = (await request('cam.screen', {'on': on ? 1 : 0})).data;
    return cameraScreen.value = data['on'] == true;
  }

  /// Reads whether the robot is currently in autonomous roam mode.
  Future<bool> refreshRoam() async {
    final data = (await request('roam')).data;
    return roam.value = data['on'] == true;
  }

  /// Turns on-device autonomous roam mode on or off.
  Future<bool> setRoam(bool on) async {
    final data = (await request('roam', {'on': on ? 1 : 0})).data;
    return roam.value = data['on'] == true;
  }

  /// Reads the synced pixel art pack metadata stored on the robot.
  Future<({int version, int count, int crc})> artInfo() async {
    final data = (await request('art.info')).data;
    return (
      version: (data['ver'] as num?)?.toInt() ?? 0,
      count: (data['count'] as num?)?.toInt() ?? 0,
      crc: (data['crc'] as num?)?.toInt() ?? 0,
    );
  }

  /// Starts uploading a new `SART` art pack to the robot's SPIFFS partition.
  Future<void> artBegin({required int size, required int crc}) =>
      request('art.begin', {'size': size, 'crc': crc});

  /// Writes one sequential chunk (1..90 bytes) of the art pack.
  Future<void> artWrite({required int offset, required Uint8List bytes}) =>
      request('art.write', {'at': offset, 'data': base64Encode(bytes)});

  /// Validates CRC32 and atomically activates the uploaded art pack.
  Future<void> artCommit() => request('art.commit');

  /// Sends the phone's current wall-clock time and local timezone offset so
  /// the robot's desk clock stays accurate without Wi-Fi.
  Future<void> syncTime([DateTime? now]) {
    final t = now ?? DateTime.now();
    return request('time.sync', {
      'ts': t.millisecondsSinceEpoch ~/ 1000,
      'tz': t.timeZoneOffset.inSeconds,
    });
  }

  /// Starts a BLE firmware OTA session; returns the firmware's recommended
  /// window size in bytes between `ota.sync` checkpoints.
  Future<int> otaBegin({required int size, required int crc}) async {
    final command = _command;
    if (command == null) throw StateError('蓝牙机器人未连接');
    final data = (await _send(command, 'ota.begin', {
      'size': size,
      'crc': crc,
    }, timeout: const Duration(seconds: 15))).data;
    return (data['window'] as num?)?.toInt() ?? 8192;
  }

  /// Writes one binary OTA packet (`[offset:u32 LE][payload]`) over `0005`
  /// without response.
  Future<void> otaWritePacket(Uint8List packet) async {
    final channel = _otaData;
    if (channel == null) throw StateError('当前固件不支持蓝牙升级');
    await channel.write(packet, withoutResponse: true);
  }

  /// Queries how many contiguous bytes the firmware has written so far.
  Future<({int written, bool active})> otaSync() async {
    final command = _command;
    if (command == null) throw StateError('蓝牙机器人未连接');
    final data = (await _send(
      command,
      'ota.sync',
      const {},
      timeout: const Duration(seconds: 5),
    )).data;
    return (
      written: (data['written'] as num?)?.toInt() ?? 0,
      active: data['active'] == true,
    );
  }

  /// Verifies CRC32, switches the boot partition, and triggers a reboot.
  Future<void> otaCommit() async {
    final command = _command;
    if (command == null) throw StateError('蓝牙机器人未连接');
    await _send(
      command,
      'ota.commit',
      const {},
      timeout: const Duration(seconds: 10),
    );
  }

  /// Aborts the current OTA session on the firmware.
  Future<void> otaAbort() => request('ota.abort');

  /// Starts a new picture on the robot's screen, filled with [background]
  /// (RGB, no alpha). The canvas stays up while it is painted.
  Future<void> canvasClear(int background) =>
      request('canvas.clear', {'bg': background & 0xffffff});

  /// Paints [cells] (`y * 16 + x`) of the robot's canvas with [rgb].
  Future<void> canvasPaint(int rgb, List<int> cells) async {
    for (final chunk in SesameBle.canvasChunks(rgb, cells)) {
      await request('canvas', chunk);
    }
  }

  /// Takes the picture off the robot's screen (back to its idle face);
  /// any other face on it stays.
  Future<void> canvasClose() => request('canvas.close');

  /// Swings one joint briefly so the user can confirm it moves.
  Future<void> wiggle(String joint) {
    lastMotionAt = DateTime.now();
    return request('wiggle', {'joint': joint});
  }

  /// Points the camera gimbal; the robot moves there smoothly. [pan]/[tilt]
  /// are absolute angles (90 is center), [dpan]/[dtilt] steps of at most 30
  /// degrees, and [vpan]/[vtilt] speeds of at most 180 degrees per second
  /// (positive: left/up) that the robot drops 500 ms after the last one.
  /// With [track], [pan]/[tilt] are one sample of a stream (head tracking)
  /// that the robot follows closely instead of moving there at a set speed.
  /// Returns the angles the robot now holds (-1 while an axis is off).
  Future<({int pan, int tilt})> gimbal({
    int? pan,
    int? tilt,
    int? dpan,
    int? dtilt,
    int? vpan,
    int? vtilt,
    bool track = false,
  }) async {
    final data = (await request('gimbal', {
      'pan': pan,
      'tilt': tilt,
      'dpan': dpan,
      'dtilt': dtilt,
      'vpan': vpan,
      'vtilt': vtilt,
      'track': track ? 1 : null,
    })).data;
    return (pan: data['pan'] as int? ?? -1, tilt: data['tilt'] as int? ?? -1);
  }

  /// Opens the encrypted provisioning link. The first time, the phone shows
  /// a pairing prompt for the six-digit passkey on the robot's screen.
  Future<void> unlockWifi() async {
    final device = _device;
    final request = _wifiRequest;
    final event = _wifiEvent;
    if (device == null || request == null || event == null) {
      throw StateError('当前固件不支持蓝牙配网，请更新固件');
    }
    if (_wifiUnlocked) return;
    if (Platform.isAndroid &&
        await device.bondState.first != BluetoothBondState.bonded) {
      // Explicit bonding gives Android a clear passkey prompt.
      await device.createBond(timeout: 120);
    }
    // On iOS this read triggers pairing.
    wifiStatus.value = WifiStatus.fromJson(
      SesameBle.decode(await event.read()),
    );
    final subscription = event.onValueReceived.listen(_onWifiEvent);
    device.cancelWhenDisconnected(subscription);
    await event.setNotifyValue(true);
    _wifiUnlocked = true;
  }

  void _onWifiEvent(List<int> value) {
    final Map<String, dynamic> data;
    try {
      data = SesameBle.decode(value);
    } on FormatException {
      return;
    }
    final response = BleResponse(data);
    if (response.id != null) {
      _pending.remove(response.id)?.complete(response);
      return;
    }
    switch (data['event']) {
      case 'wifi.status':
        wifiStatus.value = WifiStatus.fromJson(data);
      case 'wifi.ap':
        _scanResults.add(WifiNetwork.fromJson(data));
      case 'wifi.scan':
        _scanCompleter?.complete(List.of(_scanResults));
        _scanCompleter = null;
    }
  }

  Future<BleResponse> _wifiSend(
    String op, [
    Map<String, Object?> fields = const {},
  ]) async {
    await unlockWifi();
    return _send(
      _wifiRequest!,
      op,
      fields,
      timeout: const Duration(seconds: 5),
    );
  }

  /// Asks the robot to let its ESP32-CAM module accept one firmware upload
  /// and returns the one-time token for it (`X-Ota-Token`). Goes over the
  /// paired provisioning link only.
  Future<String> cameraOtaToken() async {
    final token = (await _wifiSend('cam.ota')).data['token'];
    if (token is! String || token.length != 32) {
      throw StateError('机器人未返回授权');
    }
    return token;
  }

  /// Networks the robot can see, strongest first.
  Future<List<WifiNetwork>> wifiScan() async {
    await unlockWifi();
    _scanResults.clear();
    final completer = _scanCompleter = Completer<List<WifiNetwork>>();
    await _wifiSend('wifi.scan');
    try {
      return await completer.future.timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw StateError('扫描超时');
    }
  }

  /// Stores the network on the robot and waits until it connects or fails.
  Future<WifiStatus> wifiConnect(String ssid, String password) async {
    await _wifiSend('wifi.connect', {'ssid': ssid, 'password': password});
    final done = Completer<WifiStatus>();
    void check() {
      final status = wifiStatus.value;
      if (status == null || status.ssid != ssid || done.isCompleted) return;
      if (status.state == WifiState.connected ||
          status.state == WifiState.failed) {
        done.complete(status);
      }
    }

    wifiStatus.addListener(check);
    check();
    try {
      return await done.future.timeout(const Duration(seconds: 40));
    } on TimeoutException {
      throw StateError('连接超时，请确认路由器为 2.4 GHz 且在信号范围内');
    } finally {
      wifiStatus.removeListener(check);
    }
  }

  Future<void> wifiForget() => _wifiSend('wifi.forget');

  Future<WifiStatus> refreshWifiStatus() async {
    final status = WifiStatus.fromJson((await _wifiSend('wifi.status')).data);
    wifiStatus.value = status;
    return status;
  }

  /// Silently scans for the last manually connected Sesame robot and
  /// reconnects to it. On a fresh install (no saved device) it does nothing,
  /// so nearby robots owned by others are never connected by mistake.
  Future<void> tryAutoConnect() async {
    if (_disposed ||
        connected ||
        _autoConnecting ||
        _connecting ||
        _manualDisconnect) {
      return;
    }
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    // Mark autoConnecting synchronously before any await so the first frame
    // does not flash the "连接小蛛" pill while we check the saved device.
    _autoConnecting = true;
    try {
      String? lastId;
      try {
        lastId = await AppDatabase.shared.setting(lastDeviceKey);
      } catch (_) {}
      if (lastId == null || lastId.isEmpty) return;
      if (!await _isReadySilently()) return;
      if (_disposed || connected || _manualDisconnect) return;

      final picked = Completer<BluetoothDevice?>();
      _autoScanSubscription = FlutterBluePlus.onScanResults.listen((results) {
        if (picked.isCompleted) return;
        for (final result in results) {
          if (result.device.remoteId.str == lastId) {
            picked.complete(result.device);
            return;
          }
        }
      });

      if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
      await FlutterBluePlus.startScan(
        withServices: [SesameBle.serviceUuid],
        timeout: const Duration(seconds: 6),
      );
      final target = await picked.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () => null,
      );
      await _autoScanSubscription?.cancel();
      _autoScanSubscription = null;
      if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();

      if (target != null && !_disposed && !connected && !_manualDisconnect) {
        await connect(target);
      }
    } catch (error) {
      debugPrint('BLE auto-connect skipped: $error');
    } finally {
      await _autoScanSubscription?.cancel();
      _autoScanSubscription = null;
      if (_autoConnecting) {
        _autoConnecting = false;
        if (!_disposed) notifyListeners();
      }
    }
  }

  /// Stops any pending auto-connect scan or reconnect timer.
  void cancelAutoConnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final sub = _autoScanSubscription;
    _autoScanSubscription = null;
    if (sub != null) unawaited(sub.cancel());
    if (_autoConnecting) {
      _autoConnecting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> _isReadySilently() async {
    try {
      if (!await FlutterBluePlus.isSupported) return false;
      if (Platform.isAndroid) {
        final scan = await Permission.bluetoothScan.status;
        final connect = await Permission.bluetoothConnect.status;
        if ((!scan.isGranted && !scan.isLimited) ||
            (!connect.isGranted && !connect.isLimited)) {
          return false;
        }
      }
      final state = await FlutterBluePlus.adapterState
          .where(
            (s) =>
                s != BluetoothAdapterState.unknown &&
                s != BluetoothAdapterState.turningOn,
          )
          .first
          .timeout(
            const Duration(seconds: 2),
            onTimeout: () => FlutterBluePlus.adapterStateNow,
          );
      return state == BluetoothAdapterState.on;
    } catch (_) {
      return false;
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _manualDisconnect || connected) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (!_disposed && !_manualDisconnect && !connected) {
        unawaited(tryAutoConnect());
      }
    });
  }

  Future<void> disconnect({bool manual = false}) async {
    if (manual) {
      _manualDisconnect = true;
      cancelAutoConnect();
    }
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
    _otaData = null;
    _info = const {};
    jointAngles.value = null;
    battery.value = null;
    faceStyle.value = null;
    cameraScreen.value = false;
    roam.value = false;
    _wifiRequest = null;
    _wifiEvent = null;
    _wifiUnlocked = false;
    wifiStatus.value = null;
    _scanCompleter?.completeError(StateError('蓝牙连接已断开'));
    _scanCompleter = null;
    for (final completer in _pending.values) {
      completer.completeError(StateError('蓝牙连接已断开'));
    }
    _pending.clear();
    if (wasConnected) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelAutoConnect();
    _device?.disconnect();
    _clear();
    jointAngles.dispose();
    battery.dispose();
    cameraScreen.dispose();
    roam.dispose();
    wifiStatus.dispose();
    super.dispose();
  }
}
