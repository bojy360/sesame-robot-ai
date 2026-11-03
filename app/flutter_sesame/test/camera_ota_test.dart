import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_sesame/camera/camera_ota.dart';
import 'package:flutter_test/flutter_test.dart';

/// An ESP-IDF image header plus app description, padded to [size] bytes.
Uint8List image({
  String version = '1.0.1',
  String project = 'sesame_cam',
  int chip = 0,
  int size = 10000,
}) {
  final bytes = Uint8List(size);
  final data = ByteData.sublistView(bytes);
  bytes[0] = 0xe9;
  data.setUint16(12, chip, Endian.little);
  data.setUint32(32, 0xabcd5432, Endian.little);
  bytes.setAll(48, utf8.encode(version));
  bytes.setAll(80, utf8.encode(project));
  return bytes;
}

/// Answers Dio requests in the test instead of the network.
class _Module implements HttpClientAdapter {
  _Module(this.statuses);

  /// Successive `/status` answers; the last one repeats.
  final List<Map<String, Object>> statuses;
  String? token;
  int received = 0;
  int otaStatus = 200;

  /// Drops the upload connection without answering, like a module that
  /// crashed mid-upload.
  bool dropUpload = false;

  ResponseBody _json(Object body, int status) => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.endsWith('/ota')) {
      token = options.headers['X-Ota-Token'] as String?;
      await for (final chunk in requestStream!) {
        received += chunk.length;
      }
      if (dropUpload) throw const SocketException('Connection reset by peer');
      return otaStatus == 200
          ? _json({'ok': true}, 200)
          : _json({'error': '未授权'}, otaStatus);
    }
    final status = statuses.length > 1 ? statuses.removeAt(0) : statuses.first;
    return _json(status, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('reads the version of a camera module image', () {
    expect(CameraFirmware.parse(image()).version, '1.0.1');
  });

  test('accepts the ESP32S3-CAM chip', () {
    expect(CameraFirmware.parse(image(chip: 9)).version, isNotEmpty);
  });

  test('rejects other images', () {
    expect(
      () => CameraFirmware.parse(image(project: 'sesame_robot')),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => CameraFirmware.parse(image(chip: 5)),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => CameraFirmware.parse(Uint8List(100)),
      throwsA(isA<FormatException>()),
    );
  });

  CameraOtaUpdater updater(_Module module) => CameraOtaUpdater(
    dio: Dio()..httpClientAdapter = module,
    poll: const Duration(milliseconds: 1),
    restartTimeout: const Duration(seconds: 2),
  );

  test('uploads with the token and waits for the new version', () async {
    final module = _Module([
      {'version': '1.0.0', 'uptime': 500},
      {'version': '1.0.1', 'uptime': 1},
    ]);
    final phases = <CameraOtaPhase>[];
    double? lastFraction;
    await updater(module).run(
      host: 'cam',
      firmware: CameraFirmware.parse(image()),
      grant: () async => 'ab' * 16,
      onProgress: (phase, fraction) {
        if (phases.isEmpty || phases.last != phase) phases.add(phase);
        if (phase == CameraOtaPhase.uploading) lastFraction = fraction;
      },
    );
    expect(module.token, 'ab' * 16);
    expect(module.received, 10000);
    expect(lastFraction, 1);
    expect(phases, [
      CameraOtaPhase.authorizing,
      CameraOtaPhase.uploading,
      CameraOtaPhase.restarting,
      CameraOtaPhase.done,
    ]);
  });

  test('reports a rollback to the old version', () async {
    final module = _Module([
      {'version': '1.0.0', 'uptime': 1},
    ]);
    expect(
      updater(module).run(
        host: 'cam',
        firmware: CameraFirmware.parse(image()),
        grant: () async => 'ab' * 16,
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('已恢复')),
      ),
    );
  });

  test('says when the module restarted during the upload', () async {
    final module = _Module([
      {'version': '1.0.0', 'uptime': 0, 'reset': 'int_wdt'},
    ])..dropUpload = true;
    expect(
      updater(module).run(
        host: 'cam',
        firmware: CameraFirmware.parse(image()),
        grant: () async => 'ab' * 16,
        onProgress: (_, _) {},
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          '模块在上传时重启了（int_wdt）',
        ),
      ),
    );
  });

  test('shows the module\'s reason when it refuses', () async {
    final module = _Module([
      {'version': '1.0.0', 'uptime': 1},
    ])..otaStatus = 403;
    expect(
      updater(module).run(
        host: 'cam',
        firmware: CameraFirmware.parse(image()),
        grant: () async => 'ab' * 16,
        onProgress: (_, _) {},
      ),
      throwsA(isA<StateError>().having((e) => e.message, 'message', '未授权')),
    );
  });
}
