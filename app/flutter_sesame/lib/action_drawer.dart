import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';
import 'gimbal_pad.dart';
import 'robot_pose.dart';
import 'ui/ui.dart';

/// Motions in the drawer's scrollable row; walking, stand, rest and stop
/// have their own buttons above it.
const drawerMotions = [
  'wave', 'dance', 'swim', 'point', 'pushup', 'bow', 'cute', 'shake', //
  'shrug', 'crab', 'worm', 'freaky', 'dead',
];

/// Collapsible bottom drawer: a walking pad with stand in the middle and the
/// camera gimbal pad beside it; a row with stop, rest and the model pose
/// page; and one scrollable row of the other motions. Sends commands over Bluetooth; collapsed by default so the model
/// keeps the space.
class ActionDrawer extends StatefulWidget {
  const ActionDrawer({
    super.key,
    required this.ble,
    required this.onMessage,
    required this.onPosePreview,
    this.onCommand,
  });

  final BleRobotController ble;

  /// Opens the model pose page (model only, sends nothing to the robot).
  final VoidCallback onPosePreview;

  /// Reports a result or error to the user.
  final ValueChanged<String> onMessage;

  /// A command the robot accepted.
  final ValueChanged<String>? onCommand;

  @override
  State<ActionDrawer> createState() => _ActionDrawerState();
}

class _ActionDrawerState extends State<ActionDrawer> {
  bool _open = false;
  String? _sending;

  Future<void> _send(String command) async {
    if (!widget.ble.connected) {
      widget.onMessage(connectFirst);
      return;
    }
    setState(() => _sending = command);
    try {
      await widget.ble.control(command: command);
      widget.onCommand?.call(command);
    } catch (error) {
      widget.onMessage(
        '${robotLabel(command)}失败：${error is StateError ? error.message : error}',
      );
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  /// Stop is never disabled, even while another command is in flight.
  VoidCallback? _onPressed(String command) =>
      command != 'stop' && _sending == command ? null : () => _send(command);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // No ripple or highlight when toggling the drawer.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: SizedBox(
                height: 36,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _open
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_up,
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
                      builder: (context, _) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                            child: Row(
                              children: [
                                _labeled(theme, '行走', _directionPad()),
                                const SizedBox(width: 16),
                                _labeled(
                                  theme,
                                  '云台',
                                  GimbalPad(
                                    ble: widget.ble,
                                    onMessage: widget.onMessage,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: _bottomButtons(theme),
                          ),
                          _motionRow(),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// A pad with a caption, shrunk to fit narrow screens.
  Widget _labeled(ThemeData theme, String label, Widget pad) => Expanded(
    child: Column(
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(fit: BoxFit.scaleDown, child: pad),
      ],
    ),
  );

  /// Forward/backward/left/right around a stand button.
  Widget _directionPad() => SizedBox(
    width: 180,
    height: 180,
    child: Stack(
      alignment: Alignment.center,
      children: [
        _arrow(Icons.keyboard_arrow_up, const Alignment(0, -1), 'forward'),
        _arrow(Icons.keyboard_arrow_left, const Alignment(-1, 0), 'left'),
        _arrow(Icons.keyboard_arrow_right, const Alignment(1, 0), 'right'),
        _arrow(Icons.keyboard_arrow_down, const Alignment(0, 1), 'backward'),
        IconButton.filled(
          tooltip: robotLabel('stand'),
          onPressed: _onPressed('stand'),
          icon: const Icon(Icons.accessibility_new),
          style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
        ),
      ],
    ),
  );

  Widget _arrow(IconData icon, Alignment alignment, String command) => Align(
    alignment: alignment,
    child: IconButton.filledTonal(
      tooltip: robotLabel(command),
      onPressed: _onPressed(command),
      icon: Icon(icon, size: 32),
      style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
    ),
  );

  Widget _bottomButtons(ThemeData theme) {
    // Compact row: 36 dp tall, without the 48 dp padded tap target.
    const style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.fromHeight(36)),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      iconSize: WidgetStatePropertyAll(18),
    );
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ).merge(style),
            onPressed: _onPressed('stop'),
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text('停止'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton.tonalIcon(
            style: style,
            onPressed: _onPressed('rest'),
            icon: const Icon(Icons.airline_seat_flat),
            label: Text(robotLabel('rest')),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton.tonalIcon(
            style: style,
            onPressed: widget.onPosePreview,
            icon: const Icon(Icons.tune),
            label: const Text('模型姿态'),
          ),
        ),
      ],
    );
  }

  Widget _motionRow() => SizedBox(
    height: 52,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [
        for (final motion in drawerMotions) ...[
          if (motion != drawerMotions.first) const SizedBox(width: 8),
          ActionChip(
            label: Text(robotLabel(motion)),
            onPressed: _onPressed(motion),
          ),
        ],
      ],
    ),
  );
}
