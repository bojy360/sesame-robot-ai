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
document.querySelector('model-viewer').addEventListener('load', sesameApply);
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
  Map<String, ServoState> _servos = const {};
  bool _testing = false;

  BleRobotController get _ble => widget.ble;

  void _showServos(Map<String, ServoState> states) {
    setState(() => _servos = states);
    final js = {
      for (final entry in states.entries)
        if (entry.value != ServoState.unknown) entry.key: entry.value.name,
    };
    _webView
        ?.runJavaScript('window.setServoStates?.(${jsonEncode(js)})')
        .catchError((_) {});
  }

  Future<void> _runSelfTest() async {
    setState(() => _testing = true);
    String? summary;
    try {
      summary = await ServoSelfTest(
        context: context,
        ble: _ble,
        onChanged: _showServos,
      ).run();
    } catch (error) {
      summary = '自检失败：${error is StateError ? error.message : error}';
    } finally {
      if (mounted) setState(() => _testing = false);
    }
    if (summary != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(summary)));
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
                      onWebViewCreated: (controller) => _webView = controller,
                    )
                  : const Center(child: Icon(Icons.smart_toy, size: 96)),
            ),
            if (_servos.isNotEmpty) _ServoLegend(states: _servos),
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
                              : '舵机自检需要先在「控制」页通过蓝牙连接机器人',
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
                            onPressed: _ble.connected && !_testing
                                ? _runSelfTest
                                : null,
                            icon: _testing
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

class _ServoLegend extends StatelessWidget {
  const _ServoLegend({required this.states});

  final Map<String, ServoState> states;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final joint in servoJoints)
          Chip(
            visualDensity: VisualDensity.compact,
            avatar: CircleAvatar(
              backgroundColor: states[joint]!.color,
              radius: 6,
            ),
            label: Text('$joint ${states[joint]!.label}'),
          ),
      ],
    ),
  );
}
