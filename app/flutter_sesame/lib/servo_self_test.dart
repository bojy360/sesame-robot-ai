import 'package:flutter/material.dart';

import 'ui/ui.dart';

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
Future<bool> confirmServoMotion(BuildContext context) => confirmAction(
  context,
  title: '测试舵机？',
  message: '请接通舵机电源，放稳机器人，手指远离关节。',
  confirm: '开始',
);

/// Asks whether [joint] moved. `null` means the user closed the sheet.
Future<ServoAnswer?> askServoMoved(
  BuildContext context,
  String joint,
) => showModalBottomSheet<ServoAnswer>(
  context: context,
  builder: (context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(Spacing.xl, 0, Spacing.xl, Spacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${servoLabel(joint)} 在动吗？',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: Spacing.xl),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  ),
                  onPressed: () => Navigator.pop(context, ServoAnswer.notMoved),
                  child: const Text('没动'),
                ),
              ),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.success,
                    foregroundColor: Theme.of(context).colorScheme.onSuccess,
                  ),
                  onPressed: () => Navigator.pop(context, ServoAnswer.moved),
                  child: const Text('动了'),
                ),
              ),
            ],
          ),
          const SizedBox(height: Spacing.sm),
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
