import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../ble/ble_connect_page.dart';
import '../ble/ble_robot_controller.dart';
import '../ble/sesame_ble_protocol.dart';
import '../ble/wifi_provision_page.dart';
import '../ui/ui.dart';
import '../vr/vr_camera_page.dart';
import 'camera_activity.dart';
import 'camera_rotation.dart';
import 'jpeg_frame_view.dart';
import 'mjpeg_parser.dart';
import 'wave_responder.dart';

/// Port and path of the firmware's MJPEG server (`web_controller.cpp`).
const cameraStreamPort = 81;
const cameraStreamPath = '/stream';

/// Notices a live stream that stopped delivering frames and decides whether
/// to reconnect. A camera that reboots (an ESP32-CAM whose supply dips when
/// the servos start) leaves the old connection silently open, so without
/// this the picture just froze.
class StreamRecovery {
  /// No frame for this long counts as a dead stream.
  static const stallTimeout = Duration(seconds: 3);
  static const retryDelay = Duration(seconds: 2);

  /// Enough for a module to reboot and rejoin Wi-Fi.
  static const maxRetries = 10;

  DateTime? _lastFrame;
  bool _streamed = false;
  int _retries = 0;

  /// A new connection attempt: no stall until its first frame.
  void connecting() => _lastFrame = null;

  void onFrame(DateTime now) {
    _lastFrame = now;
    _streamed = true;
    _retries = 0;
  }

  bool isStalled(DateTime now) {
    final last = _lastFrame;
    return last != null && now.difference(last) > stallTimeout;
  }

  /// After a failure: retry only a stream that worked before, and not
  /// forever. Counts the attempt.
  bool shouldRetry() {
    if (!_streamed || _retries >= maxRetries) return false;
    _retries++;
    return true;
  }
}

Uri cameraStreamUri(String ip) => Uri(
  scheme: 'http',
  host: ip,
  port: cameraStreamPort,
  path: cameraStreamPath,
);

/// Control endpoint on the ESP32-CAM module (e.g. `strobe=0|1`).
Uri cameraControlUri(String ip, Map<String, String> queryParameters) => Uri(
  scheme: 'http',
  host: ip,
  path: '/control',
  queryParameters: queryParameters,
);

/// Reads the camera's address (the robot, or its ESP32-CAM module) over the
/// encrypted BLE Wi-Fi service.
Future<String> robotCameraIp(BleRobotController ble) async {
  if (!ble.supportsWifi) {
    throw StateError('固件不支持，请更新');
  }
  final status = await ble.refreshWifiStatus();
  return status.cameraHost ??
      (throw StateError(status.cameraUnavailableReason));
}

/// Full-screen camera page.
class CameraStreamPage extends StatelessWidget {
  const CameraStreamPage({super.key, required this.ble});

  final BleRobotController ble;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: const Text('摄像头')),
    body: SafeArea(child: CameraStreamView(ble: ble)),
  );
}

/// Live video from the robot's OV2640. The robot's IP comes from the BLE
/// Wi-Fi status; the video itself travels over the local Wi-Fi network, so
/// the phone must be on the same network as the robot. The stream stops
/// when the view is disposed. While "wave back" is on, the phone watches the
/// frames for someone waving and makes the robot wave back.
class CameraStreamView extends StatefulWidget {
  const CameraStreamView({super.key, required this.ble, this.compact = false});

  final BleRobotController ble;

  /// Smaller status messages for the home page popover.
  final bool compact;

  @override
  State<CameraStreamView> createState() => _CameraStreamViewState();
}

class _CameraStreamViewState extends State<CameraStreamView> {
  HttpClient? _client;
  StreamSubscription<List<int>>? _subscription;
  final _frames = JpegFrameDecoder();
  bool _hasFrame = false;
  String? _ip;
  String? _error;
  bool _wasConnected = false;
  final _recovery = StreamRecovery();
  bool _reconnecting = false;
  Timer? _retryTimer;

  /// "Wave back" switch, remembered for the app session.
  static bool _waveEnabled = true;
  WaveResponder? _wave;

  /// Last wave could not be answered because Bluetooth is disconnected.
  bool _waveUnanswered = false;

  /// Strobe flash switch on the ESP32-CAM module; defaults to off.
  bool _strobeEnabled = false;
  bool _strobeBusy = false;

  /// Robot TFT camera-screen mirroring request in flight.
  bool _screenBusy = false;

  // Frames per second, measured over the last second.
  int _framesThisSecond = 0;
  int _fps = 0;
  Timer? _fpsTimer;

  BleRobotController get _ble => widget.ble;

  static String _describe(Object error) => switch (error) {
    StateError(:final message) => message,
    SocketException() || TimeoutException() => '连不上，请确认手机与机器人在同一 Wi-Fi',
    HttpException(:final message) => message,
    _ => '$error',
  };

  @override
  void initState() {
    super.initState();
    _wasConnected = _ble.connected;
    _ble.addListener(_onBleChanged);
    _fpsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _fps = _framesThisSecond;
        _framesThisSecond = 0;
      });
      if (_subscription != null && _recovery.isStalled(DateTime.now())) {
        _fail(StateError('画面中断'));
      }
    });
    if (_ble.connected) {
      _start();
      _refreshScreenState();
    }
  }

  @override
  void dispose() {
    _ble.removeListener(_onBleChanged);
    _fpsTimer?.cancel();
    _retryTimer?.cancel();
    final ip = _ip;
    if (_strobeEnabled && ip != null) {
      unawaited(_sendControl(ip, {'strobe': '0'}));
    }
    _stop();
    _frames.dispose();
    _wave?.close();
    super.dispose();
  }

  void _onBleChanged() {
    final connected = _ble.connected;
    if (connected) _waveUnanswered = false;
    if (connected && !_wasConnected && _subscription == null) {
      _start();
      _refreshScreenState();
    }
    _wasConnected = connected;
    if (mounted) setState(() {});
  }

  void _stop() {
    CameraActivity.shared.report(this, false);
    _subscription?.cancel();
    _subscription = null;
    _client?.close(force: true);
    _client = null;
  }

  Future<void> _start() async {
    _retryTimer?.cancel();
    _stop();
    _recovery.connecting();
    setState(() {
      _error = null;
      _hasFrame = false;
    });
    try {
      final ip = await robotCameraIp(_ble);
      if (!mounted) return;
      setState(() => _ip = ip);
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      final request = await client.getUrl(cameraStreamUri(ip));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('摄像头错误 ${response.statusCode}');
      }
      final parser = MjpegParser();
      _subscription = response.listen(
        (chunk) {
          final frames = parser.add(chunk);
          if (frames.isEmpty || !mounted) return;
          _framesThisSecond += frames.length;
          _frames.add(frames.last);
          _recovery.onFrame(DateTime.now());
          CameraActivity.shared.report(this, true);
          if (!_hasFrame || _reconnecting) {
            setState(() {
              _hasFrame = true;
              _reconnecting = false;
            });
          }
          if (_waveEnabled) _waveResponder().addFrame(frames.last);
        },
        onError: (Object error) => _fail(error),
        onDone: () => _fail(StateError('视频流已断开')),
        cancelOnError: true,
      );
    } catch (error) {
      _fail(error);
    }
  }

  void _fail(Object error) {
    _stop();
    if (!mounted) return;
    if (_recovery.shouldRetry()) {
      setState(() {
        _hasFrame = false;
        _reconnecting = true;
      });
      _retryTimer = Timer(StreamRecovery.retryDelay, () {
        if (mounted) _start();
      });
      return;
    }
    setState(() {
      _reconnecting = false;
      _error = _describe(error);
    });
  }

  /// Head-mounted view with the gimbal following the phone. The robot
  /// serves one video viewer at a time, so this view pauses meanwhile.
  Future<void> _openVr() async {
    _retryTimer?.cancel();
    _stop();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => VrCameraPage(ble: _ble)),
    );
    if (mounted && _ble.connected) _start();
  }

  /// Started on the first frame so the recognizer only loads with video.
  WaveResponder _waveResponder() {
    final existing = _wave;
    if (existing != null) return existing;
    final responder = _wave = WaveResponder(ble: _ble)
      ..onWave = (responded) {
        if (mounted) setState(() => _waveUnanswered = !responded);
      };
    responder.start();
    return responder;
  }

  void _toggleWave() {
    setState(() {
      _waveEnabled = !_waveEnabled;
      _waveUnanswered = false;
    });
    if (!_waveEnabled) {
      _wave?.close();
      _wave = null;
    }
  }

  Future<void> _sendControl(String ip, Map<String, String> params) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client
          .getUrl(cameraControlUri(ip, params))
          .timeout(const Duration(seconds: 3));
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      await response.drain<void>();
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('HTTP ${response.statusCode}');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _toggleStrobe() async {
    final ip = _ip;
    if (ip == null || _strobeBusy) return;
    final next = !_strobeEnabled;
    setState(() {
      _strobeBusy = true;
      _strobeEnabled = next;
    });
    try {
      await _sendControl(ip, {'strobe': next ? '1' : '0'});
    } catch (_) {
      if (!mounted) return;
      setState(() => _strobeEnabled = !next);
      showToast(context, '爆闪切换失败');
    } finally {
      if (mounted) setState(() => _strobeBusy = false);
    }
  }

  Future<void> _refreshScreenState() async {
    if (!_ble.supportsCameraScreen) return;
    try {
      await _ble.refreshCameraScreen();
    } catch (_) {
      // Non-fatal: the toggle stays in its last known state.
    }
  }

  Future<void> _toggleScreen() async {
    if (!_ble.supportsCameraScreen || _screenBusy) return;
    final next = !_ble.cameraScreen.value;
    setState(() => _screenBusy = true);
    try {
      await _ble.setCameraScreen(next);
    } catch (error) {
      if (!mounted) return;
      showToast(context, error is BleProtocolException ? '$error' : '投屏切换失败');
    } finally {
      if (mounted) setState(() => _screenBusy = false);
    }
  }

  Widget _screenButton(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _ble.cameraScreen,
    builder: (context, on, _) => Material(
      color: on
          ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.85)
          : Colors.black54,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: _screenBusy ? null : _toggleScreen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                on ? Icons.connected_tv : Icons.tv_off,
                size: 14,
                color: Colors.white,
              ),
              const SizedBox(width: 4),
              const Text(
                '投屏',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _strobeButton(BuildContext context) => Material(
    color: _strobeEnabled
        ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.85)
        : Colors.black54,
    borderRadius: BorderRadius.circular(4),
    child: InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: _strobeBusy ? null : _toggleStrobe,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _strobeEnabled ? Icons.flash_on : Icons.flash_off,
              size: 14,
              color: Colors.white,
            ),
            const SizedBox(width: 4),
            const Text(
              '爆闪',
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _vrButton() => Material(
    color: Colors.black54,
    borderRadius: BorderRadius.circular(4),
    child: InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: _openVr,
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.vrpano, size: 14, color: Colors.white),
            SizedBox(width: 4),
            Text('VR', style: TextStyle(color: Colors.white, fontSize: 12)),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    if (!_ble.connected) {
      return _Message(
        compact: compact,
        icon: Icons.bluetooth_disabled,
        text: connectFirst,
        action: TextButton(
          onPressed: () => Navigator.push<bool>(
            context,
            MaterialPageRoute(builder: (_) => BleConnectPage(controller: _ble)),
          ),
          child: const Text('连接蓝牙'),
        ),
      );
    }
    if (_error != null) {
      return _Message(
        compact: compact,
        icon: Icons.videocam_off,
        text: _error!,
        action: Wrap(
          spacing: 8,
          children: [
            FilledButton(onPressed: _start, child: const Text('重试')),
            if (_ble.supportsWifi)
              OutlinedButton(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => WifiProvisionPage(controller: _ble),
                  ),
                ),
                child: const Text('Wi-Fi 配网'),
              ),
          ],
        ),
      );
    }
    if (!_hasFrame) {
      return _Message(
        compact: compact,
        icon: Icons.videocam,
        text: _reconnecting ? '画面中断，正在重连…' : '连接中…',
        busy: true,
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            maxScale: 4,
            child: Center(
              child: RobotCameraFrameView(
                decoder: _frames,
                fillWhenSideways: true,
              ),
            ),
          ),
        ),
        Positioned(
          left: 8,
          top: 8,
          child: _WaveChip(
            enabled: _waveEnabled,
            status: _wave?.status,
            unanswered: _waveUnanswered,
            onTap: _toggleWave,
          ),
        ),
        Positioned(
          right: 8,
          top: 8,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_ble.supportsCameraScreen) ...[
                _screenButton(context),
                const SizedBox(width: 8),
              ],
              _strobeButton(context),
              const SizedBox(width: 8),
              Material(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(4),
                child: InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: CameraRotation.shared.rotate,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.rotate_90_degrees_cw,
                      size: 18,
                      color: Colors.white,
                      semanticLabel: '旋转画面',
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _vrButton(),
            ],
          ),
        ),
        // Bottom right, clear of the popover's bottom-left resize grip.
        Positioned(
          right: 8,
          bottom: 8,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                '$_ip · $_fps fps',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Wave back" switch showing what the recognizer sees.
class _WaveChip extends StatelessWidget {
  const _WaveChip({
    required this.enabled,
    required this.status,
    required this.unanswered,
    required this.onTap,
  });

  final bool enabled;
  final ValueNotifier<WaveStatus>? status;
  final bool unanswered;
  final VoidCallback onTap;

  static String _label(WaveStatus status, bool unanswered) => switch (status) {
    WaveStatus.starting => '启动中',
    WaveStatus.watching when unanswered => '蓝牙未连接',
    WaveStatus.watching => '向它挥手',
    WaveStatus.handSeen => '看到手了',
    WaveStatus.responding => '挥手中',
    WaveStatus.unavailable => '不可用',
  };

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    Widget chip(String text, {bool active = false}) => Material(
      color: active
          ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.85)
          : Colors.black54,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                enabled ? Icons.waving_hand : Icons.waving_hand_outlined,
                size: 14,
                color: Colors.white,
              ),
              const SizedBox(width: 4),
              Text(
                text,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
    if (!enabled) return chip('挥手');
    if (status == null) return chip(_label(WaveStatus.starting, false));
    return ValueListenableBuilder<WaveStatus>(
      valueListenable: status,
      builder: (context, value, _) => chip(
        _label(value, unanswered),
        active: value == WaveStatus.responding,
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    required this.compact,
    this.action,
    this.busy = false,
  });

  final IconData icon;
  final String text;
  final bool compact;
  final Widget? action;
  final bool busy;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: EdgeInsets.all(compact ? 16 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            const CircularProgressIndicator()
          else
            Icon(icon, size: compact ? 32 : 48, color: Colors.white54),
          SizedBox(height: compact ? 12 : 24),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white70,
              fontSize: compact ? 13 : 14,
            ),
          ),
          if (action != null) ...[SizedBox(height: compact ? 8 : 16), action!],
        ],
      ),
    ),
  );
}
