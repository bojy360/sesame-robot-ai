import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ble/ble_connect_page.dart';
import '../ble/ble_robot_controller.dart';
import '../camera/jpeg_frame_view.dart';
import '../camera/robot_camera_stream.dart';
import '../ui/ui.dart';
import 'object_labels.dart';
import 'vision_engine.dart';
import 'world_view.dart';

/// Where the page's frames come from.
enum VisionSource { robot, phone }

/// Robot vision: the robot's camera (or the phone's rear camera standing in
/// for it) finds its pose from ArUco markers lying on the table, and the
/// lower half rebuilds what it sees as a 3D world (point cloud, objects, and
/// the robot at the camera's place) while you look around.
class VisionWorldPage extends StatefulWidget {
  const VisionWorldPage({super.key, required this.ble});

  final BleRobotController ble;

  @override
  State<VisionWorldPage> createState() => _VisionWorldPageState();
}

class _VisionWorldPageState extends State<VisionWorldPage>
    with WidgetsBindingObserver {
  /// Printed marker size, kept while the App runs.
  static double _markerSize = VisionEngine.defaultMarkerSize;

  final _engine = VisionEngine();
  final _world = VisionWorldController();

  VisionSource _source = VisionSource.robot;

  /// Bumped on every source switch, so a frame still in the engine from the
  /// previous source is not drawn over the new one.
  int _sourceGeneration = 0;

  CameraController? _camera;
  String? _cameraError;
  late final _robot = RobotCameraStream(
    ble: widget.ble,
    onFrame: _onRobotFrame,
  );
  final _robotFrames = JpegFrameDecoder();
  bool _wasConnected = false;

  VisionFeatures? _features;
  bool _busy = false;
  String? _error;
  VisionResult? _result;
  WorldViewMode _mode = WorldViewMode.orbit;

  /// Frames processed per second, smoothed.
  double _fps = 0;
  DateTime? _lastFrame;

  BleRobotController get _ble => widget.ble;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The camera preview and its overlay assume an upright portrait frame.
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _wasConnected = _ble.connected;
    _ble.addListener(_onBleChanged);
    _robot.addListener(_onRobotChanged);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    _ble.removeListener(_onBleChanged);
    _robot
      ..removeListener(_onRobotChanged)
      ..dispose();
    _robotFrames.dispose();
    _camera?.dispose();
    _camera = null;
    _engine.close().ignore();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_features == null) return;
    if (state == AppLifecycleState.inactive) {
      _stopSource();
    } else if (state == AppLifecycleState.resumed) {
      _startSource();
    }
  }

  Future<void> _init() async {
    if (!VisionEngine.supported) {
      setState(() => _error = '视觉世界目前只支持 Android');
      return;
    }
    try {
      final features = await _engine.open(markerSize: _markerSize);
      if (!mounted) return;
      setState(() => _features = features);
      for (final error in features.errors) {
        debugPrint('vision: $error');
      }
    } catch (error) {
      if (mounted) setState(() => _error = '视觉模型加载失败：$error');
      return;
    }
    _startSource();
  }

  void _onBleChanged() {
    final connected = _ble.connected;
    if (_source == VisionSource.robot && _features != null) {
      if (connected && !_wasConnected) {
        _robot.start();
      } else if (!connected) {
        _robot.stop();
      }
    }
    _wasConnected = connected;
    if (mounted) setState(() {});
  }

  void _onRobotChanged() {
    if (mounted) setState(() {});
  }

  /// Starts the current source unless it already runs.
  void _startSource() {
    switch (_source) {
      case VisionSource.robot:
        if (_ble.connected && !_robot.running) _robot.start();
      case VisionSource.phone:
        if (_camera == null) _startCamera();
    }
  }

  void _stopSource() {
    _robot.stop();
    _stopCamera();
  }

  void _toggleSource() {
    _stopSource();
    setState(() {
      _source = _source == VisionSource.robot
          ? VisionSource.phone
          : VisionSource.robot;
      _sourceGeneration++;
      _result = null;
      _fps = 0;
      _lastFrame = null;
    });
    if (_features != null) _startSource();
  }

  Future<void> _startCamera() async {
    try {
      final cameras = await availableCameras();
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => throw StateError('没有后置摄像头'),
      );
      final controller = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.nv21,
      );
      _camera = controller;
      await controller.initialize();
      if (!mounted || _camera != controller) {
        await controller.dispose();
        return;
      }
      await controller.startImageStream(_onPhoneFrame);
      setState(() => _cameraError = null);
    } on CameraException catch (error) {
      _camera = null;
      if (!mounted) return;
      setState(
        () => _cameraError = error.code.contains('AccessDenied')
            ? '没有相机权限，请在系统设置中允许小蛛机器人使用相机'
            : '相机启动失败：${error.description ?? error.code}',
      );
    } catch (error) {
      _camera = null;
      if (mounted) setState(() => _cameraError = '相机启动失败：$error');
    }
  }

  void _stopCamera() {
    final controller = _camera;
    _camera = null;
    controller?.dispose();
  }

  /// The page is portrait-locked, so the rear camera's sensor orientation
  /// is the rotation that makes frames upright.
  void _onPhoneFrame(CameraImage image) {
    final controller = _camera;
    if (controller == null) return;
    _process(
      Nv21Frame(
        image,
        cameraId: controller.description.name,
        rotation: controller.description.sensorOrientation,
      ),
    );
  }

  void _onRobotFrame(Uint8List jpeg) {
    _robotFrames.add(jpeg);
    _process(JpegFrame(jpeg));
  }

  /// One frame at a time; frames arriving meanwhile are dropped.
  Future<void> _process(VisionFrame frame) async {
    if (_busy || !mounted) return;
    _busy = true;
    final generation = _sourceGeneration;
    try {
      final result = await _engine.process(frame);
      if (!mounted || generation != _sourceGeneration) return;
      _world.update(result, markerSize: _markerSize);
      final now = DateTime.now();
      final last = _lastFrame;
      if (last != null) {
        final fps = 1000 / now.difference(last).inMilliseconds.clamp(1, 5000);
        _fps = _fps == 0 ? fps : _fps * 0.9 + fps * 0.1;
      }
      _lastFrame = now;
      setState(() => _result = result);
    } catch (error) {
      debugPrint('vision frame failed: $error');
    } finally {
      _busy = false;
    }
  }

  Future<void> _reset() async {
    await _engine.reset(markerSize: _markerSize);
    _world.reset();
    if (mounted) setState(() => _result = null);
  }

  void _setMode(WorldViewMode mode) {
    setState(() => _mode = mode);
    _world.setMode(mode);
  }

  Future<void> _editMarkerSize() async {
    final text = TextEditingController(
      text: (_markerSize * 1000).toStringAsFixed(0),
    );
    final value = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('标记边长'),
        content: TextField(
          controller: text,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            suffixText: '毫米',
            helperText: '黑色方块，不含白边',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final mm = double.tryParse(text.text.trim());
              Navigator.pop(
                context,
                mm != null && mm >= 10 && mm <= 500 ? mm / 1000 : null,
              );
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (value == null || value == _markerSize) return;
    _markerSize = value;
    await _reset();
  }

  void _showHelp() {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => const Padding(
        padding: EdgeInsets.fromLTRB(24, 0, 24, 32),
        child: Text(
          '1. 打印 docs/vision/aruco-markers-a4.png（100% 比例），平放在桌上\n'
          '2. 对准标记，青色框表示已定位\n'
          '3. 慢慢移动摄像头，点云和物体会逐渐出现\n'
          '4. 让桌面占画面一部分\n'
          '5. 新标记与已定位标记同框，地图会扩展',
          style: TextStyle(height: 1.8),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final robot = _source == VisionSource.robot;
    return Scaffold(
      appBar: AppBar(
        title: const Text('视觉世界'),
        actions: [
          IconButton(
            tooltip: robot ? '切换到手机摄像头' : '切换到机器人摄像头',
            icon: Icon(robot ? Icons.smart_toy_outlined : Icons.smartphone),
            onPressed: _error == null ? _toggleSource : null,
          ),
          IconButton(
            tooltip: '标记尺寸',
            icon: const Icon(Icons.straighten),
            onPressed: _features == null ? null : _editMarkerSize,
          ),
          IconButton(
            tooltip: '清空世界',
            icon: const Icon(Icons.restart_alt),
            onPressed: _features == null ? null : _reset,
          ),
          IconButton(
            tooltip: '使用说明',
            icon: const Icon(Icons.help_outline),
            onPressed: _showHelp,
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 5,
                  child: ColoredBox(
                    color: Colors.black,
                    child: robot
                        ? _buildRobotCamera(context)
                        : _buildPhoneCamera(context),
                  ),
                ),
                _buildStatus(context),
                Expanded(flex: 6, child: _buildWorld(context)),
              ],
            ),
    );
  }

  Widget _buildPhoneCamera(BuildContext context) {
    if (_cameraError != null) {
      return _CameraMessage(
        text: _cameraError!,
        actions: [
          FilledButton(onPressed: _startCamera, child: const Text('重试')),
          OutlinedButton(
            onPressed: _toggleSource,
            child: const Text('用机器人摄像头'),
          ),
        ],
      );
    }
    final controller = _camera;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }
    final preview = controller.value.previewSize!;
    // Portrait: the preview's long side is vertical.
    final width = preview.shortestSide;
    final height = preview.longestSide;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CameraPreview(controller),
              CustomPaint(
                painter: _OverlayPainter(_result, scale: width / 360),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The robot's frames are landscape, so they are shown whole rather than
  /// cropped to the portrait pane.
  Widget _buildRobotCamera(BuildContext context) {
    if (!_ble.connected) {
      return _CameraMessage(
        text: connectFirst,
        actions: [
          FilledButton(
            onPressed: () => Navigator.push<bool>(
              context,
              MaterialPageRoute(
                builder: (_) => BleConnectPage(controller: _ble),
              ),
            ),
            child: const Text('连接蓝牙'),
          ),
          OutlinedButton(onPressed: _toggleSource, child: const Text('用手机摄像头')),
        ],
      );
    }
    final error = _robot.error;
    if (error != null) {
      return _CameraMessage(
        text: error,
        actions: [
          FilledButton(onPressed: _robot.start, child: const Text('重试')),
          OutlinedButton(onPressed: _toggleSource, child: const Text('用手机摄像头')),
        ],
      );
    }
    return ListenableBuilder(
      listenable: _robotFrames,
      builder: (context, _) {
        final image = _robotFrames.image;
        if (image == null || !_robot.live) {
          return _CameraMessage(
            text: _robot.reconnecting ? '画面中断，正在重连…' : '连接中…',
            busy: true,
          );
        }
        final width = image.width.toDouble();
        return FittedBox(
          child: SizedBox(
            width: width,
            height: image.height.toDouble(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                RawImage(image: image),
                CustomPaint(
                  painter: _OverlayPainter(_result, scale: width / 360),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatus(BuildContext context) {
    final theme = Theme.of(context);
    final result = _result;
    final stats = result?.stats;
    final tracking = result?.tracking ?? false;
    final depth = switch (stats?.depthStatus) {
      null || 'none' => '等待深度',
      'off' => '无深度模型',
      'no_table' => '桌面太少',
      'full' => '点云已满',
      _ => '深度 ${stats!.depthMs}ms',
    };
    Widget chip(IconData icon, String text, {Color? color}) => Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color ?? theme.colorScheme.outline),
          const SizedBox(width: 4),
          Text(text, style: theme.textTheme.labelSmall),
        ],
      ),
    );
    return Container(
      color: theme.colorScheme.surfaceContainer,
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  chip(
                    tracking ? Icons.my_location : Icons.location_disabled,
                    tracking
                        ? '已定位'
                        : (result == null || result.markers.isEmpty
                              ? '找标记'
                              : '标记太远'),
                    color: tracking
                        ? Colors.cyanAccent
                        : theme.colorScheme.error,
                  ),
                  chip(Icons.qr_code_2, '标记 ${stats?.mapped ?? 0}'),
                  chip(Icons.grain, '点 ${stats?.points ?? 0}'),
                  chip(Icons.layers_outlined, depth),
                  chip(Icons.speed, '${_fps.toStringAsFixed(0)} fps'),
                ],
              ),
            ),
          ),
          SegmentedButton<WorldViewMode>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: const [
              ButtonSegment(
                value: WorldViewMode.orbit,
                icon: Icon(Icons.threed_rotation, size: 18),
                tooltip: '环绕视角',
              ),
              ButtonSegment(
                value: WorldViewMode.firstPerson,
                icon: Icon(Icons.visibility_outlined, size: 18),
                tooltip: '机器人视角',
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => _setMode(s.first),
          ),
        ],
      ),
    );
  }

  Widget _buildWorld(BuildContext context) {
    return Container(
      color: const Color(0xff0b1015),
      child: Stack(
        fit: StackFit.expand,
        children: [
          VisionWorldView(controller: _world),
          if (_result != null && !_result!.tracking)
            const Positioned(
              left: 12,
              top: 10,
              child: IgnorePointer(
                child: Text(
                  '对准桌上的 ArUco 标记',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Markers and detected objects over the camera preview, in its upright
/// frame (0..1 coordinates scaled to the painter's size).
class _OverlayPainter extends CustomPainter {
  _OverlayPainter(this.result, {required this.scale});

  final VisionResult? result;

  /// Stroke and text scale, so the overlay looks the same at any preview size.
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final result = this.result;
    if (result == null) return;
    Offset at(Offset p) => Offset(p.dx * size.width, p.dy * size.height);
    for (final marker in result.markers) {
      final color = marker.mapped ? Colors.cyanAccent : Colors.white70;
      final path = Path()..addPolygon(marker.corners.map(at).toList(), true);
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * scale,
      );
      // First corner is the marker's top-left.
      canvas.drawCircle(
        at(marker.corners.first),
        4 * scale,
        Paint()..color = color,
      );
      _label(canvas, '${marker.id}', at(marker.corners.first), color);
    }
    for (final box in result.boxes) {
      final rect = Rect.fromLTRB(
        box.box.left * size.width,
        box.box.top * size.height,
        box.box.right * size.width,
        box.box.bottom * size.height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(6 * scale)),
        Paint()
          ..color = const Color(0xfff28c28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * scale,
      );
      _label(
        canvas,
        '${objectLabelZh(box.label)} ${(box.score * 100).round()}%',
        rect.topLeft,
        const Color(0xfff28c28),
      );
    }
  }

  void _label(Canvas canvas, String text, Offset at, Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: Colors.black,
          fontSize: 12 * scale,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = Rect.fromLTWH(
      at.dx,
      at.dy - painter.height - 4 * scale,
      painter.width + 8 * scale,
      painter.height + 4 * scale,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(4 * scale)),
      Paint()..color = color,
    );
    painter.paint(canvas, rect.topLeft + Offset(4 * scale, 2 * scale));
  }

  @override
  bool shouldRepaint(_OverlayPainter oldDelegate) =>
      oldDelegate.result != result || oldDelegate.scale != scale;
}

/// Status over the camera pane, with ways out.
class _CameraMessage extends StatelessWidget {
  const _CameraMessage({
    required this.text,
    this.actions = const [],
    this.busy = false,
  });

  final String text;
  final List<Widget> actions;
  final bool busy;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy) ...[
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
          ],
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    ),
  );
}
