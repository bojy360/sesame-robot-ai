import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'ble/ble_robot_controller.dart';
import 'servo_self_test.dart';

/// Recolors `Servo_<joint>` materials; states not listed keep the original
/// color. Re-applied on load in case states arrive before the model.
const _servoColorJs = r'''
const sesameColors = {
  ok: [0.1, 0.75, 0.25], fault: [0.9, 0.08, 0.08], testing: [1.0, 0.65, 0.0],
};
let sesameStates = {};
let sesameOriginal = null;
function sesameApply() {
  const viewer = document.querySelector('model-viewer');
  if (!viewer || !viewer.model) return;
  if (!sesameOriginal) {
    sesameOriginal = {};
    for (const material of viewer.model.materials) {
      if (material.name.startsWith('Servo_')) {
        sesameOriginal[material.name] =
            material.pbrMetallicRoughness.baseColorFactor.slice();
      }
    }
  }
  for (const name in sesameOriginal) {
    const material = viewer.model.getMaterialByName(name);
    const color = sesameColors[sesameStates[name.substring(6)]];
    material.pbrMetallicRoughness.setBaseColorFactor(
        color ? [...color, 1] : sesameOriginal[name]);
    material.setEmissiveFactor(color ? color.map((c) => c * 0.5) : [0, 0, 0]);
  }
}
window.setServoStates = (states) => { sesameStates = states; sesameApply(); };

// A short, still press on a servo (not a camera drag) reports its joint.
// Nearby points are sampled too because the hip servos are partly hidden.
const sesameViewer = document.querySelector('model-viewer');
let sesamePress = null;
function sesameServoAt(x, y) {
  for (const radius of [0, 10, 20]) {
    const steps = radius === 0 ? 1 : 8;
    for (let i = 0; i < steps; i++) {
      const angle = (i * 2 * Math.PI) / steps;
      const material = sesameViewer.materialFromPoint(
          x + radius * Math.cos(angle), y + radius * Math.sin(angle));
      if (material && material.name.startsWith('Servo_')) {
        return material.name.substring(6);
      }
    }
  }
  return null;
}
sesameViewer.addEventListener('load', sesameApply);
sesameViewer.addEventListener('pointerdown', (event) => {
  sesamePress = {x: event.clientX, y: event.clientY, time: Date.now()};
  sesameViewer.autoRotate = false;
});
sesameViewer.addEventListener('pointerup', (event) => {
  const press = sesamePress;
  sesamePress = null;
  if (!press || Date.now() - press.time > 500 ||
      Math.hypot(event.clientX - press.x, event.clientY - press.y) > 10) {
    return;
  }
  const joint = sesameServoAt(event.clientX, event.clientY);
  if (joint && window.SesameServoTap) window.SesameServoTap.postMessage(joint);
});
''';

/// Landing tab: an interactive 3D model of the robot, the link status and
/// the servo self-test.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.ble,
    required this.onOpenControl,
    this.showModel = true,
  });

  static const modelAsset = 'assets/models/sesame_robot.glb';

  final BleRobotController ble;
  final VoidCallback onOpenControl;
  final bool showModel;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  WebViewController? _webView;
  final _servos = {for (final joint in servoJoints) joint: ServoState.unknown};
  bool _checking = false;
  String? _activeJoint;
  bool _motionConfirmed = false;

  BleRobotController get _ble => widget.ble;

  void _setServo(String joint, ServoState state) {
    setState(() => _servos[joint] = state);
    final js = {
      for (final entry in _servos.entries)
        if (entry.value != ServoState.unknown) entry.key: entry.value.name,
    };
    _webView
        ?.runJavaScript('window.setServoStates?.(${jsonEncode(js)})')
        .catchError((_) {});
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  /// Electrical check of the PCA9685 and its channels; failures turn red.
  Future<void> _checkDrivers() async {
    setState(() => _checking = true);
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
      _toast(
        !report.driverOk
            ? '舵机驱动板 PCA9685 无响应或已复位：请检查 I2C 接线和驱动板供电'
            : failed.isEmpty
            ? '驱动板和 8 个通道正常。点击模型上的舵机，确认它们能转动'
            : '通道异常：${failed.join('、')}。其余舵机可点击模型逐个测试',
      );
    } catch (error) {
      if (mounted) _toast('自检失败：${_describe(error)}');
    } finally {
      if (mounted) setState(() => _checking = false);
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
      appBar: AppBar(title: const Text('Sesame 机器人'), centerTitle: true),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: widget.showModel
                  ? ModelViewer(
                      src: HomePage.modelAsset,
                      alt: 'Sesame 机器人 3D 模型',
                      backgroundColor: Colors.transparent,
                      cameraControls: true,
                      disablePan: true,
                      autoRotate: true,
                      autoRotateDelay: 3000,
                      cameraOrbit: '35deg 70deg auto',
                      shadowIntensity: 1,
                      exposure: 0.8,
                      interactionPrompt: InteractionPrompt.none,
                      debugLogging: false,
                      relatedJs: _servoColorJs,
                      javascriptChannels: {
                        JavascriptChannel(
                          'SesameServoTap',
                          onMessageReceived: (message) =>
                              _testServo(message.message),
                        ),
                      },
                      onWebViewCreated: (controller) => _webView = controller,
                    )
                  : const Center(child: Icon(Icons.smart_toy, size: 96)),
            ),
            Text(
              '拖动旋转模型；点击舵机让它摆动并确认是否正常',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: ListenableBuilder(
                listenable: _ble,
                builder: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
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
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                            ),
                            onPressed: _ble.connected && !_checking
                                ? _checkDrivers
                                : null,
                            icon: _checking
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.fact_check_outlined),
                            label: const Text('舵机自检'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                            ),
                            onPressed: widget.onOpenControl,
                            icon: const Icon(Icons.gamepad),
                            label: const Text('开始控制'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
