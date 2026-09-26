import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';
import 'pose_preview_page.dart';
import 'robot_model_view.dart';
import 'robot_pose.dart';
import 'servo_self_test.dart';

/// Landing tab: an interactive 3D model of the robot, the link status and
/// the servo self-test.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.ble,
    this.showModel = true,
    this.active = true,
  });

  final BleRobotController ble;
  final bool showModel;

  /// Whether this tab is visible; the 3D view pauses otherwise.
  final bool active;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Map<String, num> _modelAngles = standPose;
  final _servos = {for (final joint in servoJoints) joint: ServoState.unknown};
  String? _activeJoint;
  bool _motionConfirmed = false;
  bool _wasConnected = false;

  BleRobotController get _ble => widget.ble;

  @override
  void initState() {
    super.initState();
    _ble.addListener(_onBleChanged);
  }

  @override
  void dispose() {
    _ble.removeListener(_onBleChanged);
    super.dispose();
  }

  /// Runs the electrical check once each time Bluetooth connects.
  void _onBleChanged() {
    final connected = _ble.connected;
    if (connected && !_wasConnected) _checkDrivers();
    _wasConnected = connected;
  }

  void _setServo(String joint, ServoState state) {
    setState(() => _servos[joint] = state);
  }

  Map<String, String> get _servoColors => {
    for (final entry in _servos.entries)
      if (entry.value != ServoState.unknown) entry.key: entry.value.name,
  };

  Future<void> _openPosePreview() async {
    final angles = await Navigator.push<Map<String, num>>(
      context,
      MaterialPageRoute(
        builder: (_) => PosePreviewPage(initialAngles: _modelAngles),
      ),
    );
    if (angles != null && mounted) setState(() => _modelAngles = angles);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  /// Electrical check of the PCA9685 and its channels; failures turn red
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
        _toast('舵机驱动板 PCA9685 无响应或已复位：请检查 I2C 接线和驱动板供电');
      } else if (failed.isNotEmpty) {
        _toast('舵机通道异常：${failed.join('、')}');
      }
    } catch (error) {
      if (mounted) _toast('舵机驱动检查失败：${_describe(error)}');
    }
  }

  /// Wiggles the tapped servo and records whether the user saw it move.
  Future<void> _testServo(String joint) async {
    if (!servoJoints.contains(joint) || _activeJoint != null) return;
    if (!_ble.connected) {
      _toast('请先在「控制」页通过蓝牙连接机器人');
      return;
    }
    if (!_motionConfirmed) {
      _motionConfirmed = await confirmServoMotion(context);
      if (!_motionConfirmed || !mounted) return;
    }
    final previous = _servos[joint]!;
    _activeJoint = joint;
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sesame 机器人'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: '模型姿态',
            icon: const Icon(Icons.tune),
            onPressed: _openPosePreview,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: widget.showModel
                  ? LiveRobotModel(
                      liveAngles: _ble.jointAngles,
                      fallbackAngles: _modelAngles,
                      servoStates: _servoColors,
                      onServoTap: _testServo,
                      active: widget.active,
                    )
                  : const Center(child: Icon(Icons.smart_toy, size: 96)),
            ),
            ValueListenableBuilder<Map<String, int>?>(
              valueListenable: _ble.jointAngles,
              builder: (context, live, _) => Text(
                live == null
                    ? '拖动旋转模型；点击舵机让它摆动并确认是否正常'
                    : '模型与机器人舵机实时同步；点击舵机可单独测试',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: ListenableBuilder(
                listenable: _ble,
                builder: (context, _) => Card(
                  child: ListTile(
                    leading: Icon(
                      _ble.connected
                          ? Icons.bluetooth_connected
                          : Icons.bluetooth_disabled,
                      color: _ble.connected
                          ? Colors.greenAccent
                          : theme.colorScheme.outline,
                    ),
                    title: Text(_ble.connected ? _ble.deviceName : '蓝牙未连接'),
                    subtitle: Text(
                      _ble.connected
                          ? '固件 ${_ble.info['fw'] ?? '—'}'
                          : '舵机测试需要先在「控制」页通过蓝牙连接机器人',
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
