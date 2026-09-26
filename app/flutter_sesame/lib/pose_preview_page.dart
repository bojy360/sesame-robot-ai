import 'package:flutter/material.dart';

import 'robot_model_view.dart';
import 'robot_pose.dart';

/// Poses the 3D model by firmware joint angles. Model only: nothing is sent
/// to the robot. Pops with the final angles.
class PosePreviewPage extends StatefulWidget {
  const PosePreviewPage({super.key, required this.initialAngles});

  final Map<String, num> initialAngles;

  @override
  State<PosePreviewPage> createState() => _PosePreviewPageState();
}

class _PosePreviewPageState extends State<PosePreviewPage> {
  late Map<String, num> _angles = Map.of(widget.initialAngles);

  void _apply(Map<String, num> angles) =>
      setState(() => _angles = Map.of(angles));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope<Map<String, num>>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _angles);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('模型姿态')),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: RobotModelView(jointAngles: _angles)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text(
                  '仅调整 3D 模型，不会控制机器人。角度与固件舵机角度（0–180°）一致，模型按 SG90 速度转动。',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      label: const Text('站立'),
                      onPressed: () => _apply(standPose),
                    ),
                    ActionChip(
                      label: const Text('休息（全部 90°）'),
                      onPressed: () => _apply(restPose),
                    ),
                  ],
                ),
              ),
              for (final joint in robotJoints)
                SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      const SizedBox(width: 16),
                      SizedBox(width: 28, child: Text(joint)),
                      Expanded(
                        child: Slider(
                          value: _angles[joint]!.toDouble(),
                          max: 180,
                          divisions: 180,
                          onChanged: (value) =>
                              _apply({..._angles, joint: value.round()}),
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text('${_angles[joint]!.round()}°'),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
