import 'package:flutter/material.dart';

import '../brain/shallow_brain.dart';
import '../ui/ui.dart';
import 'robot_mode.dart';

/// App settings: robot mode (motion vs. gimbal). Shallow brain, DeepSeek,
/// brain motions, desktop pet sync, external skill (MCP), and backup UI are
/// hidden for the simplified consumer experience.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.brain});

  final ShallowBrain brain;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: ListView(
      padding: const EdgeInsets.only(bottom: Spacing.xl),
      children: [
        const SectionHeader(
          '模式',
          trailing: InfoButton(
            title: '模式',
            text: '动作模式适用于无云台版本，隐藏摄像头与云台控制；云台模式显示摄像头和云台方向键。',
          ),
        ),
        ValueListenableBuilder<RobotMode>(
          valueListenable: RobotModeStore.shared,
          builder: (context, mode, _) => ListTile(
            leading: const Icon(Icons.smart_toy_outlined),
            title: const Text('使用模式'),
            trailing: SegmentedButton<RobotMode>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: [
                for (final option in RobotMode.values)
                  ButtonSegment(value: option, label: Text(option.label)),
              ],
              selected: {mode},
              onSelectionChanged: (selection) =>
                  RobotModeStore.shared.setMode(selection.first),
            ),
          ),
        ),
      ],
    ),
  );
}
