import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'object_labels.dart';
import 'vision_engine.dart';
import 'world_view.dart';

/// Robot vision with the phone's rear camera standing in for the robot's
/// eye: the camera finds its pose from ArUco markers lying on the table, and
/// the lower half rebuilds what it sees as a 3D world (point cloud, objects,
/// and the robot at the camera's place) while you look around.
class VisionWorldPage extends StatefulWidget {
  const VisionWorldPage({super.key});

  @override
  State<VisionWorldPage> createState() => _VisionWorldPageState();
}

class _VisionWorldPageState extends State<VisionWorldPage>
    with WidgetsBindingObserver {
  /// Printed marker size, kept while the App runs.
  static double _markerSize = VisionEngine.defaultMarkerSize;

  final _engine = VisionEngine();
  final _world = VisionWorldController();

  CameraController? _camera;
  VisionFeatures? _features;
  bool _busy = false;
  String? _error;
  VisionResult? _result;
  WorldViewMode _mode = WorldViewMode.orbit;

  /// Frames processed per second, smoothed.
  double _fps = 0;
  DateTime? _lastFrame;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The camera preview and its overlay assume an upright portrait frame.
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    _camera?.dispose();
    _camera = null;
    _engine.close().ignore();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_features == null) return;
    if (state == AppLifecycleState.inactive) {
      _stopCamera();
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      _startCamera();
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
    await _startCamera();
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
      await controller.startImageStream(_onFrame);
      setState(() => _error = null);
    } on CameraException catch (error) {
      _camera = null;
      if (!mounted) return;
      setState(
        () => _error = error.code.contains('AccessDenied')
            ? '没有相机权限，请在系统设置中允许 Sesame 控制器使用相机'
            : '相机启动失败：${error.description ?? error.code}',
      );
    } catch (error) {
      _camera = null;
      if (mounted) setState(() => _error = '相机启动失败：$error');
    }
  }

  void _stopCamera() {
    final controller = _camera;
    _camera = null;
    controller?.dispose();
  }

  /// One frame at a time; frames arriving meanwhile are dropped. The page is
  /// portrait-locked, so the rear camera's sensor orientation is the
  /// rotation that makes frames upright.
  Future<void> _onFrame(CameraImage image) async {
    final controller = _camera;
    if (_busy || controller == null) return;
    _busy = true;
    try {
      final result = await _engine.process(
        Nv21Frame(
          image,
          cameraId: controller.description.name,
          rotation: controller.description.sensorOrientation,
        ),
      );
      if (!mounted) return;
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
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('用尺子量打印出来的黑色方块边长（不含白边）。尺寸不准会让整个世界按比例变大或变小。'),
            const SizedBox(height: 12),
            TextField(
              controller: text,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(suffixText: '毫米'),
            ),
          ],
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
      showDragHandle: true,
      builder: (context) => const Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Text(
          '1. 打印仓库里的 docs/vision/aruco-markers-a4.png（100% 比例，黑色方块 50 毫米），剪下一两个标记平放在桌上。\n'
          '2. 手机对准标记，看到的第一个标记就是世界原点；青色框表示已用于定位。\n'
          '3. 慢慢移动手机、稍作停顿，下方会逐渐长出桌面和物体的彩色点云；识别到的物体会以橙色方框放在桌上。\n'
          '4. 让桌面占画面一部分，深度才能按桌面标定出真实尺寸；远离标记区域时点云会停止生长。\n'
          '5. 多放几个标记并让它们和已定位的标记同框，地图会自动扩展。',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('视觉世界'),
        actions: [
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
                Expanded(flex: 5, child: _buildCamera(context)),
                _buildStatus(context),
                Expanded(flex: 6, child: _buildWorld(context)),
              ],
            ),
    );
  }

  Widget _buildCamera(BuildContext context) {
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
                    color: tracking ? Colors.cyanAccent : Colors.redAccent,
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
                  '把 ArUco 标记平放在桌上，对准它开始建图',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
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
