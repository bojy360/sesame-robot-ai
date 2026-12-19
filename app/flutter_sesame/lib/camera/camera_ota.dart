import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// ESP-IDF application image of the ESP32-CAM module firmware
/// (`firmware/espidf-cam`), checked before it is sent.
class CameraFirmware {
  CameraFirmware._(this.bytes, this.version);

  /// `project_name` of the camera module firmware.
  static const project = 'sesame_cam';

  /// `chip_id` values in the image header: ESP32-CAM (0) and ESP32S3-CAM (9).
  /// The robot is also an ESP32-S3, so [project] tells its firmware apart; the
  /// module itself rejects an image for the other chip.
  static const _cameraChips = {0, 9};
  static const _appDescMagic = 0xabcd5432;

  // esp_image_header_t (24 bytes) and the first segment header (8 bytes)
  // come before esp_app_desc_t.
  static const _descOffset = 32;
  static const _versionOffset = _descOffset + 16;
  static const _projectOffset = _descOffset + 48;
  static const _headerEnd = _descOffset + 256;

  /// Parses [bytes]; throws [FormatException] (with a message to show)
  /// for anything but a camera module firmware.
  factory CameraFirmware.parse(Uint8List bytes) {
    if (bytes.length < _headerEnd ||
        bytes[0] != 0xe9 ||
        ByteData.sublistView(bytes).getUint32(_descOffset, Endian.little) !=
            _appDescMagic) {
      throw const FormatException('不是固件文件');
    }
    if (!_cameraChips.contains(
      ByteData.sublistView(bytes).getUint16(12, Endian.little),
    )) {
      throw const FormatException('不是摄像头模块固件');
    }
    if (_text(bytes, _projectOffset) != project) {
      throw const FormatException('不是摄像头模块固件');
    }
    return CameraFirmware._(bytes, _text(bytes, _versionOffset));
  }

  final Uint8List bytes;

  /// `PROJECT_VER` of the build, e.g. "1.0.1".
  final String version;

  static String _text(Uint8List bytes, int offset) {
    final field = bytes.sublist(offset, offset + 32);
    final end = field.indexOf(0);
    return utf8.decode(
      end < 0 ? field : field.sublist(0, end),
      allowMalformed: true,
    );
  }
}

/// What the module's `GET /status` reports.
class CameraModuleStatus {
  CameraModuleStatus.fromJson(Map<String, dynamic> json)
    : version = json['version'] as String?,
      uptime = json['uptime'] as int? ?? 0,
      reset = json['reset'] as String? ?? '';

  /// Null on firmware from before version numbers (and OTA).
  final String? version;

  /// Seconds since the module started.
  final int uptime;

  /// Why it last restarted: `poweron`, `software`, `brownout`, `int_wdt`…
  final String reset;
}

/// Reads the module's status, or null when it does not answer.
Future<CameraModuleStatus?> fetchCameraModuleStatus(
  String host, {
  Dio? dio,
}) async {
  final client = dio ?? Dio();
  try {
    final response = await client.get<Map<String, dynamic>>(
      'http://$host/status',
      options: Options(
        sendTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 3),
      ),
    );
    final data = response.data;
    return data == null ? null : CameraModuleStatus.fromJson(data);
  } on DioException {
    return null;
  } finally {
    if (dio == null) client.close(force: true);
  }
}

enum CameraOtaPhase { authorizing, uploading, restarting, done }

/// Updates the ESP32-CAM module over Wi-Fi: gets a one-time token from the
/// robot ([grant], BLE `cam.ota`), posts the image to `http://host/ota`
/// with it, then waits until the module restarts with the new version.
/// The module keeps the old firmware when the new one fails to start.
class CameraOtaUpdater {
  CameraOtaUpdater({
    Dio? dio,
    this.poll = const Duration(seconds: 1),
    this.restartTimeout = const Duration(seconds: 60),
  }) : _dio = dio ?? Dio();

  final Dio _dio;
  final Duration poll;
  final Duration restartTimeout;

  static const _chunk = 4096;

  /// Runs the whole update; [onProgress] gets each phase and, while
  /// uploading, the fraction sent. Throws [StateError] with a message to
  /// show when it fails.
  Future<void> run({
    required String host,
    required CameraFirmware firmware,
    required Future<String> Function() grant,
    required void Function(CameraOtaPhase phase, double? fraction) onProgress,
  }) async {
    onProgress(CameraOtaPhase.authorizing, null);
    final token = await grant();

    onProgress(CameraOtaPhase.uploading, 0);
    final bytes = firmware.bytes;
    final started = DateTime.now();
    try {
      await _dio.post<Object?>(
        'http://$host/ota',
        data: Stream.fromIterable([
          for (var at = 0; at < bytes.length; at += _chunk)
            bytes.sublist(
              at,
              at + _chunk > bytes.length ? bytes.length : at + _chunk,
            ),
        ]),
        options: Options(
          contentType: 'application/octet-stream',
          headers: {
            'X-Ota-Token': token,
            Headers.contentLengthHeader: bytes.length,
          },
          sendTimeout: const Duration(seconds: 60),
          // The module verifies the whole image before it answers.
          receiveTimeout: const Duration(seconds: 30),
        ),
        onSendProgress: (sent, total) => onProgress(
          CameraOtaPhase.uploading,
          total > 0 ? sent / total : null,
        ),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map && data['error'] is String) {
        throw StateError(data['error'] as String);
      }
      // No answer: the module may have crashed and restarted mid-upload.
      final restarted = await _restartedSince(host, started);
      if (restarted != null) throw StateError('模块在上传时重启了（$restarted）');
      throw StateError('上传失败：${e.error ?? e.message ?? e.type.name}');
    }

    onProgress(CameraOtaPhase.restarting, null);
    final uploaded = DateTime.now();
    final deadline = uploaded.add(restartTimeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(poll);
      final status = await fetchCameraModuleStatus(host, dio: _dio);
      if (status == null) continue;
      // Still the old run until the module has restarted.
      final since = DateTime.now().difference(uploaded).inSeconds;
      if (status.uptime > since + 5) continue;
      if (status.version != firmware.version) {
        throw StateError('新固件没能启动，已恢复 ${status.version ?? '旧版本'}');
      }
      onProgress(CameraOtaPhase.done, 1);
      return;
    }
    throw StateError('模块没有重新上线');
  }

  /// The module's last reset reason if it restarted after [since], waiting
  /// up to [restartTimeout] for it to come back; null if it did not.
  Future<String?> _restartedSince(String host, DateTime since) async {
    final deadline = DateTime.now().add(restartTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final status = await fetchCameraModuleStatus(host, dio: _dio);
      if (status != null) {
        final elapsed = DateTime.now().difference(since).inSeconds;
        return status.uptime <= elapsed + 1 ? status.reset : null;
      }
      await Future<void>.delayed(poll);
    }
    return null;
  }
}
