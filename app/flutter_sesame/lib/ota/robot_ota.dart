import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../art/art_pack.dart';
import '../ble/ble_robot_controller.dart';

/// Metadata for the firmware image bundled inside the App assets.
class BundledFirmwareInfo {
  const BundledFirmwareInfo({
    required this.version,
    required this.notes,
    this.assetPath = 'assets/firmware/sesame_robot.bin',
  });

  final String version;
  final String notes;
  final String assetPath;
}

/// Parses a semantic version `major.minor.patch` (ignoring an optional leading
/// `v` and any `-pre` / `+build` suffix). Returns null for non-semver strings
/// such as git commit hashes.
(int, int, int)? parseSemver(String? raw) {
  if (raw == null) return null;
  var text = raw.trim();
  if (text.isEmpty) return null;
  if (text.startsWith('v') || text.startsWith('V')) {
    text = text.substring(1);
  }
  final core = text.split(RegExp(r'[-+]')).first;
  final parts = core.split('.');
  if (parts.length != 3) return null;
  final major = int.tryParse(parts[0]);
  final minor = int.tryParse(parts[1]);
  final patch = int.tryParse(parts[2]);
  if (major == null || minor == null || patch == null) return null;
  if (major < 0 || minor < 0 || patch < 0) return null;
  return (major, minor, patch);
}

/// Returns true when [bundled] is strictly newer than [current].
/// Non-semver strings (such as dev git hashes) return false.
bool isNewerFirmware(String bundled, String? current) {
  final target = parseSemver(bundled);
  final device = parseSemver(current);
  if (target == null || device == null) return false;
  if (target.$1 != device.$1) return target.$1 > device.$1;
  if (target.$2 != device.$2) return target.$2 > device.$2;
  return target.$3 > device.$3;
}

/// Loads the bundled firmware manifest once and exposes whether the connected
/// robot has a newer firmware available.
class RobotOtaStore extends ChangeNotifier {
  RobotOtaStore._();

  static final shared = RobotOtaStore._();

  static const manifestAssetPath = 'assets/firmware/manifest.json';

  BundledFirmwareInfo? _info;
  Future<void>? _loading;

  BundledFirmwareInfo? get info => _info;

  Future<void> load() => _loading ??= _loadInternal();

  Future<void> _loadInternal() async {
    try {
      final raw = await rootBundle.loadString(manifestAssetPath);
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final version = (decoded['version'] as String?)?.trim() ?? '';
        final notes = (decoded['notes'] as String?)?.trim() ?? '';
        if (parseSemver(version) != null) {
          _info = BundledFirmwareInfo(version: version, notes: notes);
          notifyListeners();
        }
      }
    } catch (error) {
      debugPrint('Bundled firmware manifest unavailable: $error');
    }
  }

  /// Loads the raw `.bin` bytes from the App asset bundle.
  Future<Uint8List> loadBinary(BundledFirmwareInfo firmware) async {
    final data = await rootBundle.load(firmware.assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Whether [ble] is connected to an OTA-capable robot running an older
  /// version than the bundled firmware.
  bool hasUpdate(BleRobotController ble) {
    final bundled = _info;
    if (bundled == null || !ble.connected || !ble.supportsOta) return false;
    return isNewerFirmware(bundled.version, ble.firmwareVersion);
  }
}

/// Transport abstraction for sending an OTA image (real BLE or test double).
abstract class OtaTransport {
  int get maxChunkBytes;
  Future<int> begin({required int size, required int crc});
  Future<void> writePacket(Uint8List packet);
  Future<({int written, bool active})> sync();
  Future<void> commit();
  Future<void> abort();
}

/// Production [OtaTransport] backed by [BleRobotController].
class BleOtaTransport implements OtaTransport {
  BleOtaTransport(this.ble);

  final BleRobotController ble;

  @override
  int get maxChunkBytes => ble.otaMaxChunkBytes;

  @override
  Future<int> begin({required int size, required int crc}) =>
      ble.otaBegin(size: size, crc: crc);

  @override
  Future<void> writePacket(Uint8List packet) => ble.otaWritePacket(packet);

  @override
  Future<({int written, bool active})> sync() => ble.otaSync();

  @override
  Future<void> commit() => ble.otaCommit();

  @override
  Future<void> abort() => ble.otaAbort();
}

enum RobotOtaPhase {
  idle,
  preparing,
  uploading,
  committing,
  rebooting,
  done,
  failed,
}

/// Drives a single offline BLE firmware upgrade with windowed `ota.sync`
/// recovery for dropped write-without-response packets.
class RobotOtaUpdater extends ChangeNotifier {
  static const _maxConsecutiveRewinds = 12;

  RobotOtaPhase _phase = RobotOtaPhase.idle;
  int _sentBytes = 0;
  int _totalBytes = 0;
  double _bytesPerSecond = 0;
  String? _error;
  bool _disposed = false;

  RobotOtaPhase get phase => _phase;
  int get sentBytes => _sentBytes;
  int get totalBytes => _totalBytes;
  double get bytesPerSecond => _bytesPerSecond;
  String? get error => _error;

  bool get busy =>
      _phase == RobotOtaPhase.preparing ||
      _phase == RobotOtaPhase.uploading ||
      _phase == RobotOtaPhase.committing ||
      _phase == RobotOtaPhase.rebooting;

  double get progress =>
      _totalBytes > 0 ? (_sentBytes / _totalBytes).clamp(0.0, 1.0) : 0.0;

  String get statusLabel => switch (_phase) {
    RobotOtaPhase.idle => '准备升级',
    RobotOtaPhase.preparing => '正在准备固件…',
    RobotOtaPhase.uploading => '正在传输固件…',
    RobotOtaPhase.committing => '正在校验并写入…',
    RobotOtaPhase.rebooting => '机器人正在重启…',
    RobotOtaPhase.done => '升级完成',
    RobotOtaPhase.failed => '升级失败',
  };

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  /// Uploads [image] over [transport]. When [ble] and [targetVersion] are
  /// provided, waits for the robot to reboot and reconnect to confirm the new
  /// version.
  Future<bool> start(
    Uint8List image,
    OtaTransport transport, {
    BleRobotController? ble,
    String? targetVersion,
    Duration packetDelay = const Duration(milliseconds: 2),
  }) async {
    if (busy) return false;
    _phase = RobotOtaPhase.preparing;
    _sentBytes = 0;
    _totalBytes = image.length;
    _bytesPerSecond = 0;
    _error = null;
    _emit();

    var started = false;
    try {
      final crc = computeCrc32(image);
      final window = max(
        1024,
        await transport.begin(size: image.length, crc: crc),
      );
      started = true;

      _phase = RobotOtaPhase.uploading;
      _emit();

      final chunkSize = max(20, transport.maxChunkBytes);
      final watch = Stopwatch()..start();
      var offset = 0;
      var consecutiveRewinds = 0;

      while (offset < image.length) {
        final windowEnd = min(offset + window, image.length);
        var cursor = offset;
        while (cursor < windowEnd) {
          final end = min(cursor + chunkSize, windowEnd);
          final payloadLen = end - cursor;
          final packet = Uint8List(4 + payloadLen);
          ByteData.sublistView(packet).setUint32(0, cursor, Endian.little);
          packet.setRange(4, 4 + payloadLen, image, cursor);
          await transport.writePacket(packet);
          cursor = end;
          if (packetDelay > Duration.zero) {
            await Future<void>.delayed(packetDelay);
          }
        }

        final status = await transport.sync();
        if (!status.active) {
          throw StateError('设备写入异常，已中止升级');
        }
        if (status.written < windowEnd) {
          consecutiveRewinds++;
          if (consecutiveRewinds > _maxConsecutiveRewinds) {
            throw StateError('蓝牙传输丢包过多，请靠近机器人重试');
          }
        } else {
          consecutiveRewinds = 0;
        }
        offset = status.written.clamp(0, image.length);
        _sentBytes = offset;
        final elapsedSec = watch.elapsedMilliseconds / 1000.0;
        if (elapsedSec > 0.2) {
          _bytesPerSecond = offset / elapsedSec;
        }
        _emit();
      }

      _phase = RobotOtaPhase.committing;
      _emit();
      await transport.commit();
      started = false;

      if (ble != null && targetVersion != null) {
        _phase = RobotOtaPhase.rebooting;
        _emit();
        final reconnectedVersion = await _waitForReboot(ble);
        if (reconnectedVersion != null &&
            reconnectedVersion != targetVersion &&
            parseSemver(reconnectedVersion) != null) {
          throw StateError('新固件启动异常，已自动回滚至 $reconnectedVersion');
        }
      }

      _phase = RobotOtaPhase.done;
      _emit();
      return true;
    } catch (error) {
      if (started) {
        unawaited(transport.abort().catchError((_) {}));
      }
      _phase = RobotOtaPhase.failed;
      _error = error is StateError ? error.message : '$error';
      _emit();
      return false;
    }
  }

  Future<String?> _waitForReboot(BleRobotController ble) async {
    var sawDisconnect = !ble.connected;
    final completer = Completer<String?>();
    void listener() {
      if (completer.isCompleted) return;
      if (!ble.connected) {
        sawDisconnect = true;
      } else if (sawDisconnect && ble.connected) {
        completer.complete(ble.firmwareVersion);
      }
    }

    ble.addListener(listener);
    try {
      return await completer.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () => null,
      );
    } finally {
      ble.removeListener(listener);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
