import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ble/ble_connect_page.dart';
import '../ble/ble_robot_controller.dart';
import '../camera/camera_rotation.dart';
import '../camera/jpeg_frame_view.dart';
import '../camera/robot_camera_stream.dart';
import '../data/app_database.dart';
import '../cloud/deepseek.dart';
import '../house/house_builder.dart';
import '../house/house_scan.dart';
import '../house/robot_house.dart';
import '../ui/ui.dart';
import 'object_labels.dart';
import 'vision_engine.dart';
import 'world_view.dart';
import 'scan_history.dart';
import 'scan_history_page.dart';

/// Where the page's frames come from.
enum VisionSource {
  /// The robot's camera finds its own pose from the markers it sees.
  robot,

  /// The phone's rear camera stands in for the robot's eye.
  phone,

  /// The phone looks down from a stand and locates the robot by the marker
  /// on its back; the robot's camera supplies what it sees.
  overhead,

  /// The robot stands still on the table and turns its gimbal; each frame's
  /// pose comes from the gimbal angles, without markers or the phone.
  sweep,
}

/// Robot vision: a camera finds its pose from ArUco markers lying on the
/// table, and the lower half rebuilds what it sees as a 3D world (point
/// cloud, objects, and the robot) while you look around. See [VisionSource]
/// for where the frames come from.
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
  static const _rigSetting = 'vision_robot_rig';
  static const _sweepHeightSetting = 'vision_sweep_height';

  /// Camera height above the table with the robot standing and the gimbal
  /// centred.
  static const _defaultSweepHeight = 0.13;

  /// Gimbal stops of a sweep: rows looking down, level and up, snaking
  /// left and right. Each row overlaps the one before, whose points give
  /// the scale of frames that see no table.
  static final _sweepPlan = [
    for (var pan = 10; pan <= 170; pan += 20) (pan: pan, tilt: 70),
    for (var pan = 170; pan >= 10; pan -= 20) (pan: pan, tilt: 90),
    for (var pan = 10; pan <= 170; pan += 20) (pan: pan, tilt: 110),
  ];

  /// Hold after confirmed arrival. Skip buffered video for 900 ms, then
  /// allow the native settle check and one full-size depth inference.
  static const _sweepHold = Duration(milliseconds: 2400);
  static const _sweepMoving = Duration(milliseconds: 900);

  /// How often the gimbal angles are read while tracking from above.
  static const _gimbalPoll = Duration(milliseconds: 300);

  final _engine = VisionEngine();
  final _world = VisionWorldController();
  final _housePhotos = <int, HousePhoto>{};
  bool _buildingHouse = false;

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

  RobotRig _rig = const RobotRig();
  ({int pan, int tilt}) _gimbal = (pan: 90, tilt: 90);
  Timer? _gimbalTimer;
  bool _gimbalBusy = false;

  double _sweepHeight = _defaultSweepHeight;
  bool _sweeping = false;
  bool _sweepPositioning = false;

  /// Bumped by every start and stop, so a stopped sweep's loop ends even
  /// when a new one starts during its wait.
  int _sweepRun = 0;

  /// Index of the current stop in [_sweepPlan] while sweeping.
  int _sweepStep = 0;
  DateTime _sweepMovedAt = DateTime.fromMillisecondsSinceEpoch(0);

  VisionFeatures? _features;

  /// Roles with a frame in the engine; each processes one frame at a time.
  final _busy = <VisionRole>{};
  String? _error;

  /// Latest result of the frames that build the world (robot or phone).
  VisionResult? _result;

  /// Latest overhead result, for the phone preview's markers.
  VisionResult? _trackerResult;
  WorldViewMode _mode = WorldViewMode.orbit;

  /// Frames processed per second, smoothed.
  double _fps = 0;
  DateTime? _lastFrame;

  BleRobotController get _ble => widget.ble;

  bool get _overhead => _source == VisionSource.overhead;
  bool get _sweep => _source == VisionSource.sweep;
  bool get _usesRobot => _source != VisionSource.phone;
  bool get _usesPhone =>
      _source == VisionSource.phone || _source == VisionSource.overhead;

  /// Robot frames take their pose from the rig and the gimbal angles.
  bool get _rigged => _overhead || _sweep;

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
    if (_sweeping) {
      _sweepRun++;
      _sweeping = false;
      _archiveScan(complete: false);
    }
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    _ble.removeListener(_onBleChanged);
    _gimbalTimer?.cancel();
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
      final saved = await AppDatabase.shared.setting(_rigSetting);
      if (saved != null) {
        final rig = RobotRig.fromMap(
          (jsonDecode(saved) as Map<String, Object?>),
        );
        if (rig != null) _rig = rig;
      }
      final height = double.tryParse(
        await AppDatabase.shared.setting(_sweepHeightSetting) ?? '',
      );
      if (height != null) _sweepHeight = height;
    } catch (error) {
      debugPrint('vision rig setting: $error');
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
    await _applyRig();
    _startSource();
  }

  Future<void> _applyRig() => switch (_source) {
    VisionSource.overhead => _engine.setRig(_rig),
    VisionSource.sweep => _engine.setFixedRobot(height: _sweepHeight),
    _ => _engine.setRig(null),
  };

  void _onBleChanged() {
    final connected = _ble.connected;
    if (_usesRobot && _features != null && !_viewingHistory) {
      if (connected && !_wasConnected) {
        _robot.start();
      } else if (!connected) {
        _stopSweep();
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
    if (_viewingHistory) return;
    if (_usesRobot && _ble.connected && !_robot.running) _robot.start();
    if (_usesPhone && _camera == null) _startCamera();
    if (_rigged) {
      _gimbalTimer ??= Timer.periodic(_gimbalPoll, (_) => _readGimbal());
    }
  }

  void _stopSource() {
    _stopSweep();
    _robot.stop();
    _stopCamera();
    _gimbalTimer?.cancel();
    _gimbalTimer = null;
  }

  Future<void> _selectSource(VisionSource source) async {
    if (source == _source) return;
    // A sweep's world starts at the robot, the others' at a table marker.
    final otherWorld = source == VisionSource.sweep || _sweep;
    _stopSource();
    setState(() {
      _source = source;
      _sourceGeneration++;
      _result = null;
      _trackerResult = null;
      _cameraError = null;
      _fps = 0;
      _lastFrame = null;
    });
    if (_features == null) return;
    await _applyRig();
    if (otherWorld) await _reset();
    if (mounted && _source == source) _startSource();
  }

  /// The gimbal angles the robot holds now; a robot without a gimbal keeps
  /// its camera centred.
  Future<void> _readGimbal() async {
    if (_sweeping || _gimbalBusy || !_ble.connected || !_ble.supportsGimbal) {
      return;
    }
    _gimbalBusy = true;
    try {
      final angles = await _ble.gimbal();
      _gimbal = angles;
    } catch (error) {
      debugPrint('vision gimbal: $error');
    } finally {
      _gimbalBusy = false;
    }
  }

  /// Turns the gimbal through [_sweepPlan], then back to the centre.
  Future<void> _runSweep() async {
    if (_sweeping) return;
    if (!_ble.supportsGimbal) {
      _toast('固件不支持云台，请更新');
      return;
    }
    final run = ++_sweepRun;
    bool current() => mounted && run == _sweepRun;
    setState(() {
      _sweeping = true;
      _sweepStep = 0;
    });
    var complete = false;
    try {
      _sourceGeneration++;
      _world.reset();
      await _reset();
      if (!current()) return;
      for (var i = 0; i < _sweepPlan.length; i++) {
        if (!current()) return;
        final stop = _sweepPlan[i];
        if (!await _moveSweep(stop, run)) return;
        if (mounted) setState(() => _sweepStep = i);
        await Future<void>.delayed(_sweepHold);
      }
      if (!current()) return;
      complete = await _moveSweep((pan: 90, tilt: 90), run);
    } catch (error) {
      if (current()) {
        _toast('环视中断：${error is StateError ? error.message : error}');
      }
    } finally {
      if (current()) {
        _archiveScan(complete: complete);
        setState(() {
          _sweeping = false;
          _sweepPositioning = false;
        });
      }
    }
  }

  /// The command reply reports the current angle, not arrival at the target.
  /// Wait for two readings at the target, then let buffered video drain.
  Future<bool> _moveSweep(({int pan, int tilt}) target, int run) async {
    bool current() => mounted && run == _sweepRun;
    _sweepPositioning = true;
    _sweepMovedAt = DateTime.now();
    await _ble.gimbal(pan: target.pan, tilt: target.tilt);
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    var stable = 0;
    while (current()) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!current()) return false;
      final angles = await _ble.gimbal();
      if (!current()) return false;
      stable =
          (angles.pan - target.pan).abs() <= 1 &&
              (angles.tilt - target.tilt).abs() <= 1
          ? stable + 1
          : 0;
      if (stable >= 2) {
        _gimbal = angles;
        _sweepMovedAt = DateTime.now();
        _sweepPositioning = false;
        return true;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('云台未到位');
      }
    }
    return false;
  }

  void _stopSweep() {
    if (!_sweeping) return;
    _sweepRun++;
    _archiveScan(complete: false);
    _sweeping = false;
    _sweepPositioning = false;
    _sweepMovedAt = DateTime.now();
    if (mounted) setState(() {});
  }

  Future<void>? _lastScanSave;
  void _archiveScan({required bool complete}) {
    _lastScanSave = _saveScan(complete: complete);
  }

  Future<void> _saveScan({required bool complete}) async {
    final snapshot = _world.exportPoints();
    if (snapshot.pointCount == 0) return;
    try {
      await ScanHistoryStore.shared.save(snapshot, complete: complete);
      if (mounted) _toast('点云已保存');
    } catch (error) {
      debugPrint('save scan: $error');
      if (mounted) _toast('保存失败，请重试');
    }
  }

  bool _viewingHistory = false;
  Future<void> _openHistory() async {
    if (_viewingHistory) return;
    _viewingHistory = true;
    _sourceGeneration++;
    _stopSource();
    try {
      await _lastScanSave;
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const ScanHistoryPage()));
    } finally {
      _viewingHistory = false;
      if (mounted && _features != null) _startSource();
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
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
      _overhead ? VisionRole.tracker : VisionRole.camera,
    );
  }

  void _onRobotFrame(Uint8List jpeg) {
    _robotFrames.add(jpeg);
    // While the gimbal moves to the next stop, frames are only shown.
    if (_sweep &&
        (_sweepPositioning ||
            DateTime.now().difference(_sweepMovedAt) < _sweepMoving)) {
      return;
    }
    _process(
      JpegFrame(jpeg, rotation: CameraRotation.shared.degrees),
      _rigged ? VisionRole.robot : VisionRole.camera,
    );
  }

  /// One frame per role at a time; frames arriving meanwhile are dropped.
  Future<void> _process(VisionFrame frame, VisionRole role) async {
    if (_busy.contains(role) || !mounted || _viewingHistory) return;
    _busy.add(role);
    final generation = _sourceGeneration;
    try {
      final result = await _engine.process(
        frame,
        role: role,
        gimbal: _rigged ? _gimbal : null,
      );
      if (!mounted || generation != _sourceGeneration) return;
      _world.update(result, markerSize: _markerSize);
      if (frame is JpegFrame && result.tracking && role != VisionRole.tracker) {
        final slot = _sweep
            ? (_gimbal.pan ~/ 60).clamp(0, 2) * 2 + (_gimbal.tilt >= 90 ? 1 : 0)
            : 0;
        _housePhotos[slot] = HousePhoto(
          frame.bytes,
          pose: result.pose,
          pan: _rigged ? _gimbal.pan : null,
          tilt: _rigged ? _gimbal.tilt : null,
        );
      }
      if (role == VisionRole.tracker) {
        setState(() => _trackerResult = result);
        return;
      }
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
      _busy.remove(role);
    }
  }

  Future<void> _reset() async {
    await _engine.reset(markerSize: _markerSize);
    _world.reset();
    _housePhotos.clear();
    if (mounted) {
      setState(() {
        _result = null;
        _trackerResult = null;
      });
    }
  }

  void _setMode(WorldViewMode mode) {
    setState(() => _mode = mode);
    _world.setMode(mode);
  }

  /// Table marker size, and while tracking from above the robot marker and
  /// where the robot's camera sits relative to it. All in millimetres.
  Future<void> _editSizes() => _sweep ? _editSweepHeight() : _editMarkers();

  String _mm(double metres) => (metres * 1000).toStringAsFixed(0);

  /// The camera's height above the table for a sweep.
  Future<void> _editSweepHeight() async {
    final text = TextEditingController(text: _mm(_sweepHeight));
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('尺寸'),
        content: TextField(
          controller: text,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: '摄像头离桌面高度',
            helperText: '站立、云台回正',
            suffixText: '毫米',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final mm = double.tryParse(text.text.trim());
    if (mm == null || mm < 30 || mm > 400 || mm / 1000 == _sweepHeight) return;
    _sweepHeight = mm / 1000;
    await AppDatabase.shared.setSetting(_sweepHeightSetting, '$_sweepHeight');
    if (!_sweep) return;
    await _applyRig();
    // Points so far were placed for the old height.
    await _reset();
  }

  Future<void> _editMarkers() async {
    final mm = _mm;
    final table = TextEditingController(text: mm(_markerSize));
    final robotMarker = TextEditingController(text: mm(_rig.markerSize));
    final forward = TextEditingController(text: mm(_rig.forward));
    final height = TextEditingController(text: mm(_rig.height));
    final overhead = _overhead;
    Widget field(
      TextEditingController controller,
      String label, {
      bool signed = false,
      bool autofocus = false,
    }) => TextField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: TextInputType.numberWithOptions(
        decimal: true,
        signed: signed,
      ),
      decoration: InputDecoration(labelText: label, suffixText: '毫米'),
    );
    double? read(TextEditingController c, double min, double max) {
      final value = double.tryParse(c.text.trim());
      return value != null && value >= min && value <= max
          ? value / 1000
          : null;
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('尺寸'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              field(table, '桌面标记边长', autofocus: true),
              if (overhead) ...[
                field(robotMarker, '机器人标记边长'),
                field(forward, '摄像头在标记前方', signed: true),
                field(height, '摄像头高于标记', signed: true),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final tableSize = read(table, 10, 500);
    if (overhead) {
      final size = read(robotMarker, 10, 200);
      final ahead = read(forward, -200, 200);
      final above = read(height, -200, 200);
      if (size != null && ahead != null && above != null) {
        final rig = RobotRig(markerSize: size, forward: ahead, height: above);
        _rig = rig;
        await AppDatabase.shared.setSetting(
          _rigSetting,
          jsonEncode(rig.toMap()),
        );
        if (_overhead) await _engine.setRig(rig);
      }
    }
    if (tableSize == null || tableSize == _markerSize) return;
    _markerSize = tableSize;
    await _reset();
  }

  Future<void> _buildHouse() async {
    if (!scanSceneGenerationEnabled || _buildingHouse || _sweeping) return;
    final photos = List<HousePhoto>.of(_housePhotos.values);
    final agreed = await confirmAction(
      context,
      title: '建造小屋',
      message: '将最终点云多视图和参考画面发给 DeepSeek，按扫描位置重建场景。',
      confirm: '建造',
    );
    if (!agreed || !mounted || _buildingHouse) return;
    setState(() => _buildingHouse = true);
    try {
      final generation = _sourceGeneration;
      _world.freeze();
      final scan = await _world.snapshot();
      if (!scan.usable) throw StateError('点云中没有足够的立体轮廓');
      final views = await _world.captureEvidence(scan);
      _world.resume();
      if (!mounted || generation != _sourceGeneration) {
        throw StateError('扫描已变化，请重试');
      }
      await HouseStore.shared.load();
      await HouseBuilder().build(scan, views: views, photos: photos);
      if (mounted) _toast('小屋已搬到首页');
    } catch (error) {
      if (mounted) {
        _toast(
          '建造失败：${error is StateError ? error.message : DeepSeekService.describeError(error)}',
        );
      }
    } finally {
      _world.resume();
      if (mounted) setState(() => _buildingHouse = false);
    }
  }

  void _showHelp() {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
        child: Text(
          _sweep
              ? '1. 机器人站在桌上，面朝要建模的方向，不要移动它\n'
                    '2. 点尺子图标，填摄像头离桌面的高度\n'
                    '3. 点「开始环视」，云台会低头、平视、抬头各扫一遍\n'
                    '4. 物品放在机器人前方 30～100 厘米，露出一些桌面\n'
                    '5. 换位置前先清空世界'
              : _overhead
              ? '1. 打印 docs/vision/aruco-markers-a4.png，平放在桌上\n'
                    '2. 打印 docs/vision/aruco-robot-marker-a4.png，'
                    '剪一个平贴在机器人背上，箭头朝前\n'
                    '3. 手机架在桌子上方，后置摄像头朝下，拍到桌面标记和机器人\n'
                    '4. 量出机器人摄像头相对背上标记的位置，点尺子图标填入\n'
                    '5. 绿色框表示认出了机器人；机器人停下时点云会长出来'
              : '1. 打印 docs/vision/aruco-markers-a4.png（100% 比例），平放在桌上\n'
                    '2. 对准标记，青色框表示已定位\n'
                    '3. 慢慢移动摄像头，点云和物体会逐渐出现\n'
                    '4. 让桌面占画面一部分\n'
                    '5. 新标记与已定位标记同框，地图会扩展',
          style: const TextStyle(height: 1.8),
        ),
      ),
    );
  }

  static const _sources = {
    VisionSource.robot: (Icons.smart_toy_outlined, '机器人摄像头'),
    VisionSource.phone: (Icons.smartphone, '手机摄像头'),
    VisionSource.overhead: (Icons.picture_in_picture_alt_outlined, '俯视定位'),
    VisionSource.sweep: (Icons.panorama_horizontal_outlined, '原地环视'),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('视觉世界'),
        bottom: _buildingHouse
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(),
              )
            : null,
        actions: [
          PopupMenuButton<VisionSource>(
            tooltip: '画面来源',
            enabled: _error == null,
            icon: Icon(_sources[_source]!.$1),
            initialValue: _source,
            onSelected: _selectSource,
            itemBuilder: (context) => [
              for (final MapEntry(key: source, value: (icon, label))
                  in _sources.entries)
                PopupMenuItem(
                  value: source,
                  child: ListTile(
                    leading: Icon(icon),
                    title: Text(label),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
            ],
          ),
          IconButton(
            tooltip: '点云历史',
            icon: const Icon(Icons.history),
            onPressed: _buildingHouse ? null : _openHistory,
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (value) {
              switch (value) {
                case 'save':
                  _archiveScan(complete: false);
                case 'sizes':
                  _editSizes();
                case 'reset':
                  _reset();
                case 'help':
                  _showHelp();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'save',
                enabled: !_sweeping && !_buildingHouse,
                child: const Text('保存点云'),
              ),
              PopupMenuItem(
                value: 'sizes',
                enabled: _features != null && !_sweeping && !_buildingHouse,
                child: const Text('尺寸'),
              ),
              PopupMenuItem(
                value: 'reset',
                enabled: _features != null && !_sweeping && !_buildingHouse,
                child: const Text('清空世界'),
              ),
              const PopupMenuItem(value: 'help', child: Text('使用说明')),
            ],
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
                    child: switch (_source) {
                      VisionSource.robot => _buildRobotCamera(context),
                      VisionSource.phone => _buildPhoneCamera(context),
                      VisionSource.overhead => _buildOverhead(context),
                      VisionSource.sweep => _buildSweep(context),
                    },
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
            onPressed: () => _selectSource(VisionSource.robot),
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
                painter: _OverlayPainter(
                  _overhead ? _trackerResult : _result,
                  scale: width / 360,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The robot's camera with the sweep button.
  Widget _buildSweep(BuildContext context) {
    final ready = _ble.connected && _robot.live;
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildRobotCamera(context),
        if (ready)
          Positioned(
            left: 12,
            bottom: 12,
            child: _sweeping
                ? FilledButton.tonalIcon(
                    onPressed: _stopSweep,
                    icon: const Icon(Icons.stop),
                    label: Text('停止 ${_sweepStep + 1}/${_sweepPlan.length}'),
                  )
                : FilledButton.icon(
                    onPressed: _runSweep,
                    icon: const Icon(Icons.panorama_horizontal),
                    label: const Text('开始环视'),
                  ),
          ),
      ],
    );
  }

  /// The phone's overhead view with the robot's camera in a corner.
  Widget _buildOverhead(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildPhoneCamera(context),
        Positioned(
          right: 8,
          bottom: 8,
          child: SizedBox(
            width: 160,
            height: 120,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black,
                border: Border.all(color: Colors.white54),
                borderRadius: BorderRadius.circular(4),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: _buildRobotCamera(context, compact: true),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The robot's frames are landscape, so they are shown whole rather than
  /// cropped to the portrait pane. [compact] is the overhead view's inset,
  /// where a tap does what the full pane's button would.
  Widget _buildRobotCamera(BuildContext context, {bool compact = false}) {
    void connect() => Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => BleConnectPage(controller: _ble)),
    );
    if (!_ble.connected) {
      if (compact) return _InsetMessage(text: connectFirst, onTap: connect);
      return _CameraMessage(
        text: connectFirst,
        actions: [
          FilledButton(onPressed: connect, child: const Text('连接蓝牙')),
          OutlinedButton(
            onPressed: () => _selectSource(VisionSource.phone),
            child: const Text('用手机摄像头'),
          ),
        ],
      );
    }
    final error = _robot.error;
    if (error != null) {
      if (compact) {
        return _InsetMessage(text: '$error\n轻触重试', onTap: _robot.start);
      }
      return _CameraMessage(
        text: error,
        actions: [
          FilledButton(onPressed: _robot.start, child: const Text('重试')),
          OutlinedButton(
            onPressed: () => _selectSource(VisionSource.phone),
            child: const Text('用手机摄像头'),
          ),
        ],
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([_robotFrames, CameraRotation.shared]),
      builder: (context, _) {
        final image = _robotFrames.image;
        if (image == null || !_robot.live) {
          final text = _robot.reconnecting ? '画面中断，正在重连…' : '连接中…';
          if (compact) return _InsetMessage(text: text);
          return _CameraMessage(text: text, busy: true);
        }
        // Results are in the upright frame, so the overlay is too.
        final turns = CameraRotation.shared.value;
        final sideways = turns.isOdd;
        final width = (sideways ? image.height : image.width).toDouble();
        return FittedBox(
          child: SizedBox(
            width: width,
            height: (sideways ? image.width : image.height).toDouble(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                RotatedBox(
                  quarterTurns: turns,
                  child: RawImage(image: image),
                ),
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
    // From above, whether the robot is located shows in the overhead frames.
    final result = _overhead ? _trackerResult : _result;
    final stats = result?.stats;
    final tracking = result?.tracking ?? false;
    final markers = result?.markers ?? const <MarkerSighting>[];
    final lost = switch (_source) {
      VisionSource.sweep => '等待画面',
      _ when markers.isEmpty => '找标记',
      VisionSource.overhead when !markers.any((m) => m.mapped) => '找桌面标记',
      VisionSource.overhead when !markers.any((m) => m.robot) => '找机器人',
      _ => '标记太远',
    };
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
                    tracking ? '已定位' : lost,
                    color: tracking
                        ? Colors.cyanAccent
                        : theme.colorScheme.error,
                  ),
                  if (!_sweep)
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
          if (scanSceneGenerationEnabled)
            Positioned(
              right: Spacing.md,
              bottom: Spacing.md,
              child: FilledButton.icon(
                onPressed:
                    _buildingHouse ||
                        _sweeping ||
                        (_result?.stats.points ?? 0) < 200
                    ? null
                    : _buildHouse,
                icon: const Icon(Icons.cottage_outlined),
                label: Text(_buildingHouse ? '建造中…' : '建造小屋'),
              ),
            ),
          if (_result != null && !_result!.tracking)
            Positioned(
              left: 12,
              top: 10,
              child: IgnorePointer(
                child: Text(
                  _overhead ? '让手机同时拍到桌面标记和机器人' : '对准桌上的 ArUco 标记',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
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
      final color = marker.robot
          ? Colors.greenAccent
          : (marker.mapped ? Colors.cyanAccent : Colors.white70);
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
      _label(
        canvas,
        marker.robot ? '机器人' : '${marker.id}',
        at(marker.corners.first),
        color,
      );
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

/// Status inside the overhead view's small robot inset.
class _InsetMessage extends StatelessWidget {
  const _InsetMessage({required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ),
    ),
  );
}
