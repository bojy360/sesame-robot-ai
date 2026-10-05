import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';
import 'camera_activity.dart';
import 'camera_stream_page.dart';
import 'mjpeg_parser.dart';

/// The robot's MJPEG stream without a view: connects over the camera
/// address from BLE, hands each newest frame to [onFrame], and reconnects a
/// stalled stream like [CameraStreamView] does. Listeners hear about
/// [live], [reconnecting] and [error] changes.
class RobotCameraStream extends ChangeNotifier {
  RobotCameraStream({required this.ble, required this.onFrame});

  final BleRobotController ble;
  final void Function(Uint8List jpeg) onFrame;

  HttpClient? _client;
  StreamSubscription<List<int>>? _subscription;
  final _recovery = StreamRecovery();
  Timer? _stallTimer;
  Timer? _retryTimer;
  bool _running = false;
  bool _disposed = false;

  /// Bumped by [start] and [stop], so an older attempt still awaiting the
  /// network gives up.
  int _attempt = 0;

  /// Frames are arriving.
  bool live = false;

  /// The stream broke and a retry is pending or connecting.
  bool reconnecting = false;

  /// Why the stream stopped for good; [start] clears it.
  String? error;

  bool get running => _running;

  Future<void> start() async {
    _retryTimer?.cancel();
    _close();
    final attempt = ++_attempt;
    _running = true;
    _recovery.connecting();
    error = null;
    live = false;
    _notify();
    _stallTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_subscription != null && _recovery.isStalled(DateTime.now())) {
        _fail(StateError('画面中断'));
      }
    });
    try {
      final ip = await robotCameraIp(ble);
      if (attempt != _attempt) return;
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      final request = await client.getUrl(cameraStreamUri(ip));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (attempt != _attempt) {
        client.close(force: true);
        return;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('摄像头错误 ${response.statusCode}');
      }
      final parser = MjpegParser();
      _subscription = response.listen(
        (chunk) {
          final frames = parser.add(chunk);
          if (frames.isEmpty || !_running) return;
          _recovery.onFrame(DateTime.now());
          CameraActivity.shared.report(this, true);
          if (!live || reconnecting) {
            live = true;
            reconnecting = false;
            _notify();
          }
          onFrame(frames.last);
        },
        onError: (Object error) => _fail(error),
        onDone: () => _fail(StateError('视频流已断开')),
        cancelOnError: true,
      );
    } catch (error) {
      if (attempt == _attempt) _fail(error);
    }
  }

  /// Stops the stream; [start] connects again.
  void stop() {
    _attempt++;
    _running = false;
    _retryTimer?.cancel();
    _stallTimer?.cancel();
    _stallTimer = null;
    _close();
    live = false;
    reconnecting = false;
    _notify();
  }

  void _close() {
    CameraActivity.shared.report(this, false);
    _subscription?.cancel();
    _subscription = null;
    _client?.close(force: true);
    _client = null;
  }

  void _fail(Object cause) {
    _close();
    live = false;
    if (_recovery.shouldRetry()) {
      reconnecting = true;
      _retryTimer = Timer(StreamRecovery.retryDelay, () {
        if (_running) start();
      });
    } else {
      _running = false;
      reconnecting = false;
      _stallTimer?.cancel();
      _stallTimer = null;
      error = switch (cause) {
        StateError(:final message) => message,
        SocketException() || TimeoutException() => '连不上，请确认手机与机器人在同一 Wi-Fi',
        HttpException(:final message) => message,
        _ => '$cause',
      };
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    stop();
    _disposed = true;
    super.dispose();
  }
}
