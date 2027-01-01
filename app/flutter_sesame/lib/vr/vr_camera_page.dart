import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ble/ble_robot_controller.dart';
import '../camera/camera_activity.dart';
import '../camera/camera_rotation.dart';
import '../camera/camera_stream_page.dart';
import '../camera/jpeg_frame_view.dart';
import '../camera/mjpeg_parser.dart';
import 'head_tracking.dart';

/// Head-mounted view of the robot's camera: landscape, full screen, the same
/// frame side by side for a phone VR headset, while the camera gimbal turns
/// with the wearer's head. Tapping the screen (the headset's button) makes
/// the current head direction "straight ahead"; back exits.
class VrCameraPage extends StatefulWidget {
  const VrCameraPage({super.key, required this.ble});

  final BleRobotController ble;

  /// How often at most a new gimbal target is sent; each waits for the
  /// previous one, and the robot smooths between them.
  static const sendInterval = Duration(milliseconds: 40);

  @override
  State<VrCameraPage> createState() => _VrCameraPageState();
}

class _VrCameraPageState extends State<VrCameraPage> {
  final _aim = HeadAim();
  HeadPose? _pose;
  StreamSubscription<HeadPose>? _poses;
  String? _headError;

  ({int pan, int tilt})? _target;
  ({int pan, int tilt})? _sent;
  bool _sending = false;
  Timer? _sendTimer;
  String? _gimbalError;

  HttpClient? _client;
  StreamSubscription<List<int>>? _video;
  final _frames = JpegFrameDecoder();
  bool _hasFrame = false;
  final _recovery = StreamRecovery();
  Timer? _retryTimer;
  String? _videoError;
  int _framesThisSecond = 0;
  int _fps = 0;
  Timer? _fpsTimer;

  /// Shows "recentered" briefly after a tap.
  Timer? _recenteredTimer;

  BleRobotController get _ble => widget.ble;

  bool get _canAim => _ble.connected && _ble.supportsGimbal;

  @override
  void initState() {
    super.initState();
    CameraRotation.shared.load();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _fpsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _fps = _framesThisSecond;
        _framesThisSecond = 0;
      });
      if (_video != null && _recovery.isStalled(DateTime.now())) {
        _videoFailed(StateError('画面中断'));
      }
    });
    if (!_ble.connected) {
      _videoError = '请先连接蓝牙';
    } else {
      _startVideo();
    }
    if (!_ble.supportsGimbal) {
      _gimbalError = '固件不支持云台';
    } else if (_ble.connected) {
      // Start from the center so the first recentered pose matches it.
      _ble.gimbal(pan: 90, tilt: 90).catchError((_) => (pan: -1, tilt: -1));
    }
    _poses = headPoses().listen(_onPose, onError: _onHeadError);
    _sendTimer = Timer.periodic(VrCameraPage.sendInterval, (_) => _send());
  }

  @override
  void dispose() {
    _poses?.cancel();
    _sendTimer?.cancel();
    _fpsTimer?.cancel();
    _recenteredTimer?.cancel();
    _retryTimer?.cancel();
    _stopVideo();
    _frames.dispose();
    if (_canAim) {
      _ble.gimbal(pan: 90, tilt: 90).catchError((_) => (pan: -1, tilt: -1));
    }
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _onPose(HeadPose pose) {
    _pose = pose;
    if (!_aim.centered) _aim.recenter(pose);
    _target = _aim.aim(pose);
  }

  void _onHeadError(Object error) {
    if (!mounted) return;
    setState(
      () => _headError = switch (error) {
        PlatformException(:final message?) => message,
        MissingPluginException() => '头部追踪仅支持 Android',
        _ => '头部追踪不可用：$error',
      },
    );
  }

  void _recenter() {
    final pose = _pose;
    if (pose == null) return;
    _aim.recenter(pose);
    _target = _aim.aim(pose);
    _recenteredTimer?.cancel();
    _recenteredTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _recenteredTimer = null);
    });
    setState(() {});
  }

  /// Sends the latest target if it changed, one request at a time, so a
  /// slow link drops stale targets instead of queueing them.
  void _send() {
    final target = _target;
    if (target == null || target == _sent || _sending || !_canAim) return;
    _sending = true;
    _ble
        .gimbal(pan: target.pan, tilt: target.tilt, track: true)
        .then((_) {
          _sent = target;
          if (_gimbalError != null && mounted) {
            setState(() => _gimbalError = null);
          }
        })
        .catchError((Object error) {
          if (!mounted) return;
          setState(
            () => _gimbalError =
                '云台控制失败：${error is StateError ? error.message : error}',
          );
        })
        .whenComplete(() => _sending = false);
  }

  void _stopVideo() {
    CameraActivity.shared.report(this, false);
    _video?.cancel();
    _video = null;
    _client?.close(force: true);
    _client = null;
  }

  Future<void> _startVideo() async {
    _retryTimer?.cancel();
    _stopVideo();
    _recovery.connecting();
    try {
      final ip = await robotCameraIp(_ble);
      if (!mounted) return;
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      final request = await client.getUrl(cameraStreamUri(ip));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('机器人返回错误 ${response.statusCode}');
      }
      final parser = MjpegParser();
      _video = response.listen(
        (chunk) {
          final frames = parser.add(chunk);
          if (frames.isEmpty || !mounted) return;
          _framesThisSecond += frames.length;
          _frames.add(frames.last);
          _recovery.onFrame(DateTime.now());
          CameraActivity.shared.report(this, true);
          if (!_hasFrame || _videoError != null) {
            setState(() {
              _hasFrame = true;
              _videoError = null;
            });
          }
        },
        onError: (Object error) => _videoFailed(error),
        onDone: () => _videoFailed(StateError('视频流已断开')),
        cancelOnError: true,
      );
    } catch (error) {
      _videoFailed(error);
    }
  }

  void _videoFailed(Object error) {
    _stopVideo();
    if (!mounted) return;
    if (_recovery.shouldRetry()) {
      // Keeps showing the last picture meanwhile.
      setState(() => _videoError = '画面中断，正在重连…');
      _retryTimer = Timer(StreamRecovery.retryDelay, () {
        if (mounted) _startVideo();
      });
      return;
    }
    setState(
      () => _videoError = switch (error) {
        StateError(:final message) => message,
        SocketException() || TimeoutException() => '连不上，请确认手机与机器人在同一 Wi-Fi',
        _ => '$error',
      },
    );
  }

  String get _status {
    final errors = [?_videoError, ?_headError, ?_gimbalError];
    if (errors.isNotEmpty) return errors.join('\n');
    if (_recenteredTimer != null) return '已校准';
    final sent = _sent;
    final angles = sent == null ? '' : '${sent.pan}° / ${sent.tilt}° · ';
    return '$angles$_fps fps · 轻触校准';
  }

  @override
  Widget build(BuildContext context) {
    Widget eye() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Both eyes show the same decoded picture.
          if (_hasFrame)
            Center(
              child: RobotCameraFrameView(
                decoder: _frames,
                fillWhenSideways: true,
              ),
            )
          else if (_videoError == null)
            const Center(child: CircularProgressIndicator()),
          Align(
            alignment: const Alignment(0, 0.85),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  _status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _recenter,
        child: Stack(
          children: [
            Row(
              children: [
                Expanded(child: eye()),
                const SizedBox(
                  width: 2,
                  child: ColoredBox(color: Colors.white12),
                ),
                Expanded(child: eye()),
              ],
            ),
            // For leaving before the phone goes into the headset; the
            // system back gesture also works.
            Positioned(
              left: 4,
              top: 4,
              child: IconButton(
                tooltip: '退出 VR',
                color: Colors.white54,
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Positioned(
              right: 4,
              top: 4,
              child: IconButton(
                tooltip: '旋转画面',
                color: Colors.white54,
                icon: const Icon(Icons.rotate_90_degrees_cw),
                onPressed: CameraRotation.shared.rotate,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
