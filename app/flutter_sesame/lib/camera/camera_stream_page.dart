import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../ble/ble_connect_page.dart';
import '../ble/ble_robot_controller.dart';
import '../ble/sesame_ble_protocol.dart';
import '../ble/wifi_provision_page.dart';
import 'mjpeg_parser.dart';

/// Port and path of the firmware's MJPEG server (`web_controller.cpp`).
const cameraStreamPort = 81;
const cameraStreamPath = '/stream';

Uri cameraStreamUri(String ip) => Uri(
  scheme: 'http',
  host: ip,
  port: cameraStreamPort,
  path: cameraStreamPath,
);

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
/// when the view is disposed.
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
  Uint8List? _frame;
  String? _ip;
  String? _error;
  bool _wasConnected = false;

  // Frames per second, measured over the last second.
  int _framesThisSecond = 0;
  int _fps = 0;
  Timer? _fpsTimer;

  BleRobotController get _ble => widget.ble;

  static String _describe(Object error) => switch (error) {
    StateError(:final message) => message,
    SocketException() || TimeoutException() => '无法连接机器人，请确认手机和机器人在同一个 Wi-Fi 网络',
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
    });
    if (_ble.connected) _start();
  }

  @override
  void dispose() {
    _ble.removeListener(_onBleChanged);
    _fpsTimer?.cancel();
    _stop();
    super.dispose();
  }

  void _onBleChanged() {
    final connected = _ble.connected;
    if (connected && !_wasConnected && _subscription == null) _start();
    _wasConnected = connected;
    if (mounted) setState(() {});
  }

  void _stop() {
    _subscription?.cancel();
    _subscription = null;
    _client?.close(force: true);
    _client = null;
  }

  Future<void> _start() async {
    _stop();
    setState(() {
      _error = null;
      _frame = null;
    });
    try {
      final ip = await _resolveIp();
      if (!mounted) return;
      setState(() => _ip = ip);
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      final request = await client.getUrl(cameraStreamUri(ip));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('机器人返回错误 ${response.statusCode}，请确认固件支持视频流且摄像头已接好');
      }
      final parser = MjpegParser();
      _subscription = response.listen(
        (chunk) {
          final frames = parser.add(chunk);
          if (frames.isEmpty || !mounted) return;
          _framesThisSecond += frames.length;
          setState(() => _frame = frames.last);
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
    setState(() => _error = _describe(error));
  }

  /// Reads the robot's IP over the encrypted BLE Wi-Fi service.
  Future<String> _resolveIp() async {
    if (!_ble.supportsWifi) {
      throw StateError('当前固件不支持读取网络状态，请更新固件');
    }
    final status = await _ble.refreshWifiStatus();
    if (status.state != WifiState.connected || status.ip.isEmpty) {
      throw StateError('机器人未连接 Wi-Fi（${status.label}），请先配网');
    }
    return status.ip;
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    if (!_ble.connected) {
      return _Message(
        compact: compact,
        icon: Icons.bluetooth_disabled,
        text: '请先连接蓝牙，App 需要通过蓝牙读取机器人的 IP 地址',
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
    if (_frame == null) {
      return _Message(
        compact: compact,
        icon: Icons.videocam,
        text: '正在连接摄像头…\n首次读取网络状态时，手机会弹出蓝牙配对窗口，请输入机器人屏幕上显示的 6 位数字。',
        busy: true,
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            maxScale: 4,
            child: Center(
              child: Image.memory(
                _frame!,
                gaplessPlayback: true,
                fit: BoxFit.contain,
              ),
            ),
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
