import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'action_drawer.dart';
import 'art/art_sync.dart';
import 'ble/battery_indicator.dart';
import 'ble/ble_connect_page.dart';
import 'brain/doodle.dart';
import 'brain/mind_sheet.dart';
import 'brain/mind_state.dart';
import 'brain/shallow_brain.dart';
import 'memory/memory_models.dart';
import 'paint/paint_page.dart';
import 'ble/ble_robot_controller.dart';
import 'camera/camera_activity.dart';
import 'camera/camera_popover.dart';
import 'face_library.dart';
import 'data/app_database.dart';
import 'house/robot_house.dart';
import 'ota/robot_ota.dart';
import 'robot_info_page.dart';
import 'robot_model_view.dart';
import 'robot_pose.dart';
import 'servo_self_test.dart';
import 'settings/robot_mode.dart';
import 'sketch/doodle_bubble.dart';
import 'sketch/pixel_sketch.dart';
import 'ui/ui.dart';
import 'vr/vr_camera_page.dart';

/// Lets others (the app's agent) do what the home page's camera buttons
/// do, while the page is built.
class HomeRemote {
  _HomePageState? _page;

  bool get attached => _page != null;
  bool get cameraOpen => _page?._cameraAnchor != null;

  /// Opens the camera bubble; false when the page is not built or not in
  /// gimbal mode.
  bool openCamera() {
    final page = _page;
    if (page == null || !RobotModeStore.shared.value.isGimbal) return false;
    page._openCamera();
    return true;
  }

  void closeCamera() => _page?._closeCamera();

  /// Pushes the VR view; the future ends when it is closed.
  Future<void> openVr() async => _page?._openVr();
}

/// The app's only page: the Bluetooth link, an interactive 3D model of the
/// robot with the servo self-test, and a drawer of direction and motion
/// buttons.
class HomePage extends StatefulWidget {
  static const viewSettingKey = 'home_room_view_v1';
  const HomePage({
    super.key,
    required this.ble,
    required this.brain,
    this.showModel = true,
    this.visible = true,
    this.onOpenDoodle,
    this.sketch,
    this.remote,
  });

  final BleRobotController ble;

  final HomeRemote? remote;

  /// The robot's inner voice; its thoughts show over the model's head and
  /// its moods on the robot's face.
  final ShallowBrain brain;

  final bool showModel;

  /// False while another tab is showing; the 3D view then stops rendering.
  final bool visible;

  /// Opens the robot's picture in the 画板 tab.
  final ValueChanged<Doodle>? onOpenDoodle;

  /// The 画板 drawing, offered as a sticker in 涂装.
  final PixelSketch? sketch;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final Map<String, num> _modelAngles = standPose;
  final _servos = {for (final joint in servoJoints) joint: ServoState.unknown};
  String? _activeJoint;
  bool _motionConfirmed = false;
  bool _roamConfirmed = false;
  bool _roamBusy = false;
  bool _wasConnected = false;
  String _face = 'idle';

  /// The scene around the robot; null shows the robot alone.
  HomeScene? _scene;
  int _viewRevision = 0;
  Future<void> _viewWrites = Future.value();

  /// Repair mode: the model is exploded and [_piece] is the picked part.
  bool _repair = false;
  String? _piece;

  /// Keeps the model turning for demos; on at launch, off after a drag.
  bool _spin = true;

  /// Camera icon rect while the camera bubble is open.
  Rect? _cameraAnchor;
  final _cameraIconKey = GlobalKey();

  BleRobotController get _ble => widget.ble;
  ShallowBrain get _brain => widget.brain;

  @override
  void initState() {
    super.initState();
    _ble.addListener(_onBleChanged);
    RobotModeStore.shared.addListener(_onModeChanged);
    unawaited(RobotOtaStore.shared.load());
    HouseStore.room.load();
    HouseStore.forest.load();
    HouseStore.lake.load();
    _loadHomeView();
    _brain
      ..onFace = _showBrainFace
      ..senses = _senses;
    widget.remote?._page = this;
  }

  Future<void> _loadHomeView() async {
    final revision = _viewRevision;
    try {
      final saved = await AppDatabase.shared.setting(HomePage.viewSettingKey);
      if (!mounted || revision != _viewRevision) return;
      setState(
        () => _scene = HomeScene.values
            .where((scene) => scene.name == saved)
            .firstOrNull,
      );
    } catch (error) {
      debugPrint('Home view: $error');
    }
  }

  void _toggleRepair() => setState(() {
    _repair = !_repair;
    _piece = null;
  });

  void _showScene(HomeScene? scene) {
    _viewRevision++;
    setState(() => _scene = scene);
    // Keep rapid taps in order, including writes still running on page exit.
    _viewWrites = _viewWrites
        .then(
          (_) => AppDatabase.shared.setSetting(
            HomePage.viewSettingKey,
            scene?.name ?? 'robot',
          ),
        )
        .catchError((Object error) {
          debugPrint('Save home view: $error');
          if (mounted) showToast(context, '保存失败，请重试');
        });
  }

  String? _lastCommand;
  DateTime? _lastCommandAt;

  /// Real facts about the body, for the brain's prompt.
  List<String> _senses() {
    final command = _lastCommand;
    return [
      _ble.connected
          ? '身体：蓝牙已连接（${_ble.deviceName}），能真的动起来'
          : '身体：蓝牙没连上，现在只能在手机里想',
      '屏幕表情：${moodFaces[_face]?.label ?? robotLabel(_face)}',
      if (command != null && _lastCommandAt != null)
        '最近一次动作指令：${robotLabel(command)}（${ago(_lastCommandAt!, DateTime.now())}）',
    ];
  }

  @override
  void dispose() {
    _brainTapTimer?.cancel();
    if (widget.remote?._page == this) widget.remote?._page = null;
    _ble.removeListener(_onBleChanged);
    RobotModeStore.shared.removeListener(_onModeChanged);
    _brain
      ..onFace = null
      ..senses = null;
    super.dispose();
  }

  /// Runs the electrical check once each time Bluetooth connects.
  void _onBleChanged() {
    final connected = _ble.connected;
    if (connected && !_wasConnected) {
      _checkDrivers();
      if (_ble.supportsRoam) {
        unawaited(_ble.refreshRoam().catchError((_) => false));
      }
      if (_ble.supportsArt) {
        unawaited(ArtSync.shared.syncIfNeeded(_ble));
      }
      _brain.note(EventKind.body, '和身体连上了，可以动起来了', arousal: 0.2);
    } else if (!connected && _wasConnected) {
      ArtSync.shared.reset();
      _brain.note(EventKind.body, '和身体断开了连接', valence: -0.1);
    }
    _wasConnected = connected;
  }

  /// A face chosen by the brain: on the model, and on the robot when
  /// connected.
  void _showBrainFace(String face) {
    if (!mounted) return;
    setState(() => _face = face);
    // The robot's screen shows the picture until the bubble is closed.
    if (_ble.connected && !(_brain.showsDoodle && _ble.supportsCanvas)) {
      _ble.control(face: face).catchError((_) {});
    }
  }

  int _brainTaps = 0;
  Timer? _brainTapTimer;

  /// Three quick taps on the brain make the robot draw a picture right
  /// away (a shortcut for demos); one or two taps poke it once the taps
  /// stop.
  void _onBrainTap() {
    _brainTapTimer?.cancel();
    if (++_brainTaps >= 3) {
      _brainTaps = 0;
      unawaited(_drawNow());
      return;
    }
    _brainTapTimer = Timer(const Duration(milliseconds: 400), () {
      _brainTaps = 0;
      _pokeBrain();
    });
  }

  Future<void> _drawNow() async {
    final failed = await _brain.draw();
    if (failed != null && mounted) _toast(failed);
  }

  /// Tapping the brain lights it up, or makes it think right away.
  void _pokeBrain() {
    if (_brain.enabled) {
      _brain.poke();
    } else {
      enableBrain(context, _brain);
    }
  }

  void _setServo(String joint, ServoState state) {
    setState(() => _servos[joint] = state);
  }

  Map<String, String> get _servoColors => {
    for (final entry in _servos.entries)
      if (entry.value != ServoState.unknown) entry.key: entry.value.name,
  };

  Future<void> _toggleRoam() async {
    if (_roamBusy) return;
    if (!_ble.connected) {
      _toast(connectFirst);
      return;
    }
    if (!_ble.supportsRoam) {
      _toast('固件不支持，请更新');
      return;
    }
    final next = !_ble.roam.value;
    if (next && !_roamConfirmed) {
      final ok = await confirmAction(
        context,
        title: '开启自由模式？',
        message: '小蛛会自己走动和做动作，断开手机后仍会继续',
        confirm: '开启',
      );
      if (!ok || !mounted) return;
      _roamConfirmed = true;
    }
    setState(() => _roamBusy = true);
    try {
      await _ble.setRoam(next);
    } catch (error) {
      if (mounted) _toast('切换失败：${_describe(error)}');
    } finally {
      if (mounted) setState(() => _roamBusy = false);
    }
  }

  Future<void> _openBle() async {
    final connected = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => BleConnectPage(controller: _ble)),
    );
    if (connected == true && mounted) _toast('已连接');
  }

  void _toast(String message) {
    if (message == connectFirst) {
      final messenger = ScaffoldMessenger.of(context);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            action: SnackBarAction(label: '去连接', onPressed: _openBle),
          ),
        );
      return;
    }
    showToast(context, message);
  }

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  /// Checks the servo driver and its leg channels. Failures turn red
  /// and are reported. Passing channels stay untouched until tapped.
  Future<void> _checkDrivers() async {
    try {
      final report = await _ble.selfTest();
      if (!mounted) return;
      final failed = <String>[];
      for (final joint in servoJoints) {
        final ok = report.driverOk && report.channelOk[joint] == true;
        if (!ok) {
          failed.add(joint);
          _setServo(joint, ServoState.fault);
        } else if (_servos[joint] == ServoState.fault) {
          _setServo(joint, ServoState.unknown);
        }
      }
      if (!report.driverOk) {
        _toast('舵机驱动未就绪');
      } else if (failed.isNotEmpty) {
        _toast('舵机通道异常：${failed.join('、')}');
      }
    } catch (error) {
      if (mounted) _toast('舵机驱动检查失败：${_describe(error)}');
    }
  }

  /// Face picker for the model's screen; sends the face to the robot when
  /// Bluetooth is connected, otherwise only the model shows it.
  Future<void> _pickFace() async {
    final face = await showFacePicker(context, current: _face);
    if (face == null || !mounted) return;
    if (!_ble.connected) {
      setState(() => _face = face);
      _toast('未连接，仅预览');
      return;
    }
    try {
      await _ble.control(face: face);
      if (mounted) setState(() => _face = face);
      _brain.note(
        EventKind.face,
        '主人给我换了个表情：${moodFaces[face]?.label ?? face}',
        social: -0.15,
        valence: 0.15,
      );
    } catch (error) {
      if (mounted) _toast('切换表情失败：${_describe(error)}');
    }
  }

  /// Wiggles the tapped servo and records whether the user saw it move.
  Future<void> _testServo(String joint) async {
    if (!servoJoints.contains(joint) || _activeJoint != null) return;
    if (!_ble.connected) {
      _toast(connectFirst);
      return;
    }
    if (!_motionConfirmed) {
      _motionConfirmed = await confirmServoMotion(context);
      if (!_motionConfirmed || !mounted) return;
    }
    final previous = _servos[joint]!;
    _activeJoint = joint;
    _brain.note(
      EventKind.servo,
      '主人在检查我的 $joint 关节',
      social: -0.05,
      curiosity: 0.1,
    );
    _setServo(joint, ServoState.testing);
    ServoAnswer? answer;
    try {
      do {
        await _ble.wiggle(joint);
        if (!mounted) return;
        answer = await askServoMoved(context, joint);
      } while (answer == ServoAnswer.retry && mounted);
      if (!mounted) return;
      _setServo(joint, switch (answer) {
        ServoAnswer.moved => ServoState.ok,
        ServoAnswer.notMoved => ServoState.fault,
        _ => previous,
      });
    } catch (error) {
      if (!mounted) return;
      _setServo(joint, previous);
      _toast('$joint 测试失败：${_describe(error)}');
    } finally {
      _activeJoint = null;
    }
  }

  void _onModeChanged() {
    if (!RobotModeStore.shared.value.isGimbal && _cameraAnchor != null) {
      _closeCamera();
    } else if (mounted) {
      setState(() {});
    }
  }

  /// Opens the camera bubble under the icon. It stays open while the rest
  /// of the page is used; only its close button removes it.
  void _openCamera() {
    if (_cameraAnchor != null) return;
    final context = _cameraIconKey.currentContext;
    if (context == null) return;
    final box = context.findRenderObject()! as RenderBox;
    setState(() => _cameraAnchor = box.localToGlobal(Offset.zero) & box.size);
  }

  void _closeCamera() {
    if (_cameraAnchor != null) setState(() => _cameraAnchor = null);
  }

  /// The robot serves one video viewer at a time and [page] watches it, so
  /// the camera bubble closes meanwhile and comes back after.
  Future<void> _pushVideoPage(Widget page) async {
    final hadCamera = _cameraAnchor != null;
    _closeCamera();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
    if (hadCamera && mounted) _openCamera();
  }

  Future<void> _onHouseTap(String event) async {
    final scene = _scene;
    if (scene == null) return;
    final store = HouseStore.of(scene);
    final house = store.value;
    if (house == null) return;
    final pieces = event.split(':');
    if (pieces.length != 2) return;
    final index = int.tryParse(pieces[1]);
    if (index == null) return;
    if (pieces[0] == 'prop' && index >= 0 && index < house.objects.length) {
      final name = house.objects[index].name;
      _toast(name);
      _brain.note(
        EventKind.command,
        '主人摸了摸${scene.place}的$name',
        curiosity: 0.1,
        social: -0.05,
      );
    }
  }

  Future<void> _showHouseEvidence(RobotHouse house) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => FractionallySizedBox(
          heightFactor: 0.85,
          child: SafeArea(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(Spacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('重建依据', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: Spacing.md),
                    if (house.version == 1)
                      const Text('旧版小屋未保存点云成像，请重新扫描建造。')
                    else ...[
                      Text(
                        '${house.pointCount} 点 · ${house.objects.length} 区域',
                      ),
                      for (final view in house.views) ...[
                        const SizedBox(height: Spacing.md),
                        Text(view['label']!),
                        Image.memory(
                          base64Decode(view['jpeg']!),
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Text('视图无法显示'),
                        ),
                      ],
                      for (final object in house.objects)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Text(object.sourceId),
                          title: Text(object.name),
                          subtitle: Text(object.evidence),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> _openVr() => _pushVideoPage(VrCameraPage(ble: _ble));

  @override
  Widget build(BuildContext context) {
    final cameraAnchor = _cameraAnchor;
    final showGimbal = RobotModeStore.shared.value.isGimbal;
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: _ble,
          builder: (context, _) {
            final colors = Theme.of(context).colorScheme;
            final connected = _ble.connected;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(Radii.sm),
                  onTap: _openBle,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Spacing.xs,
                      vertical: Spacing.xs,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          label: connected ? '蓝牙已连接' : '蓝牙未连接',
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: connected
                                  ? colors.success
                                  : colors.outline,
                            ),
                          ),
                        ),
                        const SizedBox(width: Spacing.sm),
                        const Text('小蛛机器人', overflow: TextOverflow.fade),
                      ],
                    ),
                  ),
                ),
                BatteryIndicator(ble: _ble),
              ],
            );
          },
        ),
        actions: [
          // The camera bubble's arrow points at this icon.
          if (showGimbal)
            IconButton(
              key: _cameraIconKey,
              tooltip: '摄像头',
              icon: const CameraLiveIcon(),
              onPressed: _openCamera,
            ),
          // Block programming (lib/program/) entry is hidden for now.
          IconButton(
            tooltip: '涂装',
            icon: const Icon(Icons.palette_outlined),
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => PaintPage(
                  angles: _modelAngles,
                  sketch: widget.sketch,
                  doodle: _brain.doodle,
                ),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: Listenable.merge([_ble, RobotOtaStore.shared]),
            builder: (context, _) => IconButton(
              tooltip: '机器人信息',
              icon: Badge(
                isLabelVisible: RobotOtaStore.shared.hasUpdate(_ble),
                child: const Icon(Icons.info_outline),
              ),
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => RobotInfoPage(ble: _ble)),
              ),
            ),
          ),
        ],
      ),
      // The drawer handles the bottom inset so its background reaches the edge.
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: widget.showModel
                        ? ListenableBuilder(
                            listenable: Listenable.merge([
                              _brain,
                              HouseStore.room,
                              HouseStore.forest,
                              HouseStore.lake,
                            ]),
                            builder: (context, _) => LiveRobotModel(
                              house: _scene != null && !_repair
                                  ? HouseStore.of(_scene!).value
                                  : null,
                              explode: _repair,
                              spin: _spin,
                              onSpinOff: () => setState(() => _spin = false),
                              onPieceTap: (piece) =>
                                  setState(() => _piece = piece),
                              onHouseTap: _onHouseTap,
                              liveAngles: _ble.jointAngles,
                              fallbackAngles: _modelAngles,
                              servoStates: _servoColors,
                              onServoTap: _testServo,
                              face: _face,
                              onScreenTap: _pickFace,
                              brain: _brain.isDrawing
                                  ? 'drawing'
                                  : _brain.phase.name,
                              urge: _brain.urge.value,
                              thought: _brain.latest?.text,
                              thoughtSerial: _brain.bubbleSerial,
                              onBrainTap: _onBrainTap,
                              onBrainLongPress: () =>
                                  showMindSheet(context, _brain),
                              onThoughtDone: _brain.bubbleDone,
                              active: widget.visible,
                            ),
                          )
                        : const Center(child: Icon(Icons.smart_toy, size: 96)),
                  ),
                  Positioned(
                    top: Spacing.sm,
                    right: Spacing.md,
                    child: IconButton.filledTonal(
                      tooltip: '表情',
                      icon: const Icon(Icons.sentiment_satisfied_alt_outlined),
                      onPressed: _pickFace,
                    ),
                  ),
                  Positioned(
                    top: Spacing.sm,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: ListenableBuilder(
                        listenable: _ble,
                        builder: (context, _) => AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: _ble.connected || _ble.autoConnecting
                              ? const SizedBox.shrink()
                              : FilledButton.icon(
                                  key: const ValueKey('ble-connect'),
                                  onPressed: _openBle,
                                  icon: const Icon(Icons.bluetooth, size: 18),
                                  label: const Text('连接小蛛'),
                                ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: Spacing.md,
                    left: Spacing.md,
                    right: Spacing.md,
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        HouseStore.room,
                        HouseStore.forest,
                        HouseStore.lake,
                      ]),
                      builder: (context, _) => Row(
                        children: [
                          IconButton(
                            tooltip: _repair ? '退出维修' : '维修模式',
                            isSelected: _repair,
                            onPressed: widget.showModel ? _toggleRepair : null,
                            icon: const Icon(Icons.handyman_outlined),
                            selectedIcon: const Icon(Icons.handyman),
                          ),
                          if (!_repair) ...[
                            if (_scene case final scene?)
                              if (HouseStore.of(scene).value case final house?
                                  when scanSceneGenerationEnabled &&
                                      house.version == 2)
                                IconButton(
                                  tooltip: '重建依据',
                                  icon: const Icon(Icons.fact_check_outlined),
                                  onPressed: () => _showHouseEvidence(house),
                                ),
                            // null is the robot alone, without a scene.
                            SegmentedButton<HomeScene?>(
                              segments: [
                                const ButtonSegment(
                                  value: null,
                                  icon: Icon(Icons.smart_toy_outlined),
                                  tooltip: '只看机器人',
                                ),
                                for (final scene in HomeScene.values)
                                  ButtonSegment(
                                    value: scene,
                                    label: Text(scene.label),
                                  ),
                              ],
                              selected: {_scene},
                              showSelectedIcon: false,
                              style: const ButtonStyle(
                                visualDensity: VisualDensity.compact,
                              ),
                              onSelectionChanged: (selection) =>
                                  _showScene(selection.single),
                            ),
                          ],
                          const Spacer(),
                          if (_repair && _piece != null)
                            Chip(label: Text(pieceLabel(_piece!))),
                          const Spacer(),
                        ],
                      ),
                    ),
                  ),
                  if (widget.showModel)
                    Positioned(
                      top: Spacing.sm,
                      left: Spacing.md,
                      child: IconButton(
                        tooltip: _spin ? '停止旋转' : '自动旋转',
                        isSelected: _spin,
                        onPressed: () => setState(() => _spin = !_spin),
                        icon: const Icon(Icons.threesixty),
                      ),
                    ),
                  // The robot's latest picture, pinned top-right; the thought
                  // bubble floats over the model's head, so they don't meet.
                  Positioned(
                    top: Spacing.sm,
                    right: Spacing.md,
                    child: ListenableBuilder(
                      listenable: _brain,
                      builder: (context, _) => DoodleBubble(
                        doodle: _brain.store.doodleHidden || _repair
                            ? null
                            : _brain.doodle,
                        artist: _brain.artist,
                        onTap: () {
                          final doodle = _brain.doodle;
                          if (doodle != null) widget.onOpenDoodle?.call(doodle);
                        },
                        onClose: _brain.store.hideDoodle,
                      ),
                    ),
                  ),
                  // Spans the model area under the app bar and stops above
                  // the action drawer. The body is full width, so the icon's
                  // global x is this Stack's x.
                  if (cameraAnchor != null)
                    CameraPopover(
                      anchorX: cameraAnchor.center.dx,
                      ble: _ble,
                      onClose: () => setState(() => _cameraAnchor = null),
                    ),
                ],
              ),
            ),
            ActionDrawer(
              ble: _ble,
              showGimbal: showGimbal,
              onToggleRoam: _toggleRoam,
              roamBusy: _roamBusy,
              onMessage: _toast,
              onCommand: (command) {
                _lastCommand = command;
                _lastCommandAt = DateTime.now();
                _brain.note(
                  EventKind.command,
                  command == 'stop' ? '主人让我停下来' : '主人让我${robotLabel(command)}',
                  boredom: -0.2,
                  social: -0.1,
                  energy: -0.03,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
