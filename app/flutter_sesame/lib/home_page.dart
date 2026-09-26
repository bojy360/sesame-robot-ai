import 'package:flutter/material.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';

import 'ble/ble_robot_controller.dart';

/// Landing tab: an interactive 3D model of the robot and the link status.
class HomePage extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Sesame 机器人'), centerTitle: true),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: showModel
                  ? const ModelViewer(
                      src: modelAsset,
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
                    )
                  : const Center(child: Icon(Icons.smart_toy, size: 96)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '拖动旋转，双指缩放查看模型',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  ListenableBuilder(
                    listenable: ble,
                    builder: (context, _) => Card(
                      child: ListTile(
                        leading: Icon(
                          ble.connected
                              ? Icons.bluetooth_connected
                              : Icons.bluetooth_disabled,
                          color: ble.connected
                              ? Colors.greenAccent
                              : theme.colorScheme.outline,
                        ),
                        title: Text(ble.connected ? ble.deviceName : '蓝牙未连接'),
                        subtitle: Text(
                          ble.connected
                              ? '固件 ${ble.info['fw'] ?? '—'}'
                              : '可在「控制」页通过蓝牙或 Wi-Fi 连接机器人',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: onOpenControl,
                    icon: const Icon(Icons.gamepad),
                    label: const Text('开始控制'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
