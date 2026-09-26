import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';

enum ServoState { unknown, testing, ok, fault }

/// Joints in test order, matching firmware names and `Servo_<joint>` in the
/// 3D model.
const servoJoints = ['R1', 'R2', 'L1', 'L2', 'R3', 'R4', 'L3', 'L4'];

String servoLabel(String joint) =>
    '$joint · ${const {'1', '2'}.contains(joint.substring(1)) ? '髋关节' : '膝关节'}';

extension ServoStateStyle on ServoState {
  Color get color => switch (this) {
    ServoState.unknown => Colors.grey,
    ServoState.testing => Colors.amber,
    ServoState.ok => Colors.green,
    ServoState.fault => Colors.red,
  };

  String get label => switch (this) {
    ServoState.unknown => '未检测',
    ServoState.testing => '检测中',
    ServoState.ok => '正常',
    ServoState.fault => '异常',
  };
}

enum _Answer { moved, notMoved, retry, abort }

/// Runs the two-stage servo self-test and reports state changes through
/// [onChanged]. SG90 servos have no feedback, so a servo only counts as OK
/// after its channel passes the electrical check *and* the user confirms it
/// moved.
class ServoSelfTest {
  ServoSelfTest({
    required this.context,
    required this.ble,
    required this.onChanged,
  });

  final BuildContext context;
  final BleRobotController ble;
  final void Function(Map<String, ServoState> states) onChanged;
  final _states = {for (final joint in servoJoints) joint: ServoState.unknown};

  void _set(String joint, ServoState state) {
    _states[joint] = state;
    onChanged(Map.unmodifiable(_states));
  }

  /// Returns a one-line summary, or `null` if the user cancelled up front.
  Future<String?> run() async {
    if (!await _confirmStart()) return null;
    onChanged(Map.unmodifiable(_states));

    final report = await ble.selfTest();
    if (!report.driverOk) {
      for (final joint in servoJoints) {
        _set(joint, ServoState.fault);
      }
      return '舵机驱动板 PCA9685 无响应或已复位：请检查 I2C 接线和驱动板供电';
    }
    for (final joint in servoJoints) {
      if (report.channelOk[joint] != true) _set(joint, ServoState.fault);
    }

    for (final joint in servoJoints) {
      if (_states[joint] == ServoState.fault) continue;
      if (!context.mounted) return null;
      _set(joint, ServoState.testing);
      _Answer? answer;
      do {
        await ble.wiggle(joint);
        if (!context.mounted) return null;
        answer = await _ask(joint);
      } while (answer == _Answer.retry);
      if (answer == _Answer.abort || answer == null) {
        _set(joint, ServoState.unknown);
        return '自检已中止';
      }
      _set(joint, answer == _Answer.moved ? ServoState.ok : ServoState.fault);
    }

    final faults = [
      for (final joint in servoJoints)
        if (_states[joint] == ServoState.fault) joint,
    ];
    return faults.isEmpty
        ? '自检完成：8 个舵机全部正常'
        : '自检完成：${faults.length} 个异常（${faults.join('、')}），请检查舵机插头、线缆和 5V 舵机电源';
  }

  Future<bool> _confirmStart() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('舵机自检'),
          content: const Text(
            '先检查舵机驱动板和每个通道，然后让 8 个舵机依次小幅摆动，由你确认是否在动。\n\n'
            '开始前请接通舵机电源，把机器人放稳或托在手中，手指远离关节。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('开始'),
            ),
          ],
        ),
      ) ==
      true;

  Future<_Answer?> _ask(String joint) => showModalBottomSheet<_Answer>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${servoLabel(joint)} 舵机在摆动吗？',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            const Text('3D 模型中黄色高亮的舵机正在小幅来回摆动约 2 秒。'),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: Colors.red),
                    onPressed: () => Navigator.pop(context, _Answer.notMoved),
                    child: const Text('没动'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.green,
                    ),
                    onPressed: () => Navigator.pop(context, _Answer.moved),
                    child: const Text('动了'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, _Answer.abort),
                  child: const Text('中止自检'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, _Answer.retry),
                  child: const Text('再摆一次'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
