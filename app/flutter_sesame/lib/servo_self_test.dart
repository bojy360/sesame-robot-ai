import 'package:flutter/material.dart';

/// Servo self-test state. SG90 servos have no feedback, so a servo only
/// counts as OK after its channel passes the electrical check *and* the user
/// confirms it moved.
enum ServoState { unknown, testing, ok, fault }

/// Joint names shared with the firmware and `Servo_<joint>` in the 3D model.
const servoJoints = ['R1', 'R2', 'L1', 'L2', 'R3', 'R4', 'L3', 'L4'];

String servoLabel(String joint) =>
    '$joint · ${const {'1', '2'}.contains(joint.substring(1)) ? '髋关节' : '膝关节'}';

enum ServoAnswer { moved, notMoved, retry }

/// Safety reminder shown before the first servo is moved.
Future<bool> confirmServoMotion(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('舵机测试'),
        content: const Text(
          '点击模型上的舵机，对应的舵机会小幅来回摆动约 2 秒，由你确认是否在动。\n\n'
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

/// Asks whether [joint] moved. `null` means the user closed the sheet.
Future<ServoAnswer?> askServoMoved(
  BuildContext context,
  String joint,
) => showModalBottomSheet<ServoAnswer>(
  context: context,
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
          const Text('模型中黄色高亮的舵机正在小幅来回摆动约 2 秒。'),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.red),
                  onPressed: () => Navigator.pop(context, ServoAnswer.notMoved),
                  child: const Text('没动'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.green),
                  onPressed: () => Navigator.pop(context, ServoAnswer.moved),
                  child: const Text('动了'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.pop(context, ServoAnswer.retry),
              child: const Text('再摆一次'),
            ),
          ),
        ],
      ),
    ),
  ),
);
