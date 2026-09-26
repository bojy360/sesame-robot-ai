import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';
import 'robot_pose.dart';

/// Motions offered in the home drawer, in display order after "stop".
const drawerMotions = [
  'stand', 'rest', 'forward', 'backward', 'left', 'right', 'wave', //
  'dance', 'swim', 'point', 'pushup', 'bow', 'cute', 'shake', 'shrug',
  'crab', 'worm', 'freaky', 'dead',
];

/// Collapsible bottom drawer with one scrollable row of motion buttons. Sends
/// commands over Bluetooth; collapsed by default so the model keeps the space.
class ActionDrawer extends StatefulWidget {
  const ActionDrawer({super.key, required this.ble, required this.onMessage});

  final BleRobotController ble;

  /// Reports a result or error to the user.
  final ValueChanged<String> onMessage;

  @override
  State<ActionDrawer> createState() => _ActionDrawerState();
}

class _ActionDrawerState extends State<ActionDrawer> {
  bool _open = false;
  String? _sending;

  Future<void> _send(String command) async {
    if (!widget.ble.connected) {
      widget.onMessage('请先点击左上角蓝牙图标连接机器人');
      return;
    }
    setState(() => _sending = command);
    try {
      await widget.ble.control(command: command);
    } catch (error) {
      widget.onMessage(
        '${robotLabel(command)}失败：${error is StateError ? error.message : error}',
      );
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            onTap: () => setState(() => _open = !_open),
            child: SizedBox(
              height: 36,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    _open ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
                    size: 20,
                  ),
                  const SizedBox(width: 4),
                  Text('动作', style: theme.textTheme.labelLarge),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: !_open
                ? const SizedBox(width: double.infinity)
                : ListenableBuilder(
                    listenable: widget.ble,
                    builder: (context, _) => SizedBox(
                      height: 52,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        children: [
                          ActionChip(
                            avatar: const Icon(Icons.stop_circle_outlined),
                            label: const Text('停止'),
                            backgroundColor: theme.colorScheme.errorContainer,
                            onPressed: () => _send('stop'),
                          ),
                          for (final motion in drawerMotions) ...[
                            const SizedBox(width: 8),
                            ActionChip(
                              label: Text(robotLabel(motion)),
                              onPressed: _sending == motion
                                  ? null
                                  : () => _send(motion),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
