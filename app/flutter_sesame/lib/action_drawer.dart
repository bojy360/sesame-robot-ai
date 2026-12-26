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
/// camera gimbal pad beside it, plus two horizontally scrollable rows of other
/// motions. Sends commands over Bluetooth; collapsed by default so the model
/// keeps the space.
class ActionDrawer extends StatefulWidget {
  const ActionDrawer({
    super.key,
    required this.ble,
    required this.onMessage,
    this.showGimbal = false,
    this.onToggleRoam,
    this.roamBusy = false,
    this.onCommand,
  });

  final BleRobotController ble;

  /// Whether to show the camera gimbal pad beside the walking pad.
  final bool showGimbal;

  /// Toggles firmware autonomous roam mode.
  final VoidCallback? onToggleRoam;
  final bool roamBusy;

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
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Spacing.md,
                Spacing.sm,
                Spacing.md,
                Spacing.sm,
              ),
              child: Row(
                children: [
                  if (widget.onToggleRoam != null) ...[
                    Expanded(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: widget.ble.roam,
                        builder: (context, active, _) => active
                            ? FilledButton.icon(
                                onPressed: widget.roamBusy
                                    ? null
                                    : widget.onToggleRoam,
                                icon: const Icon(
                                  Icons.stop_circle_outlined,
                                  size: 18,
                                ),
                                label: const Text('自由模式'),
                              )
                            : FilledButton.tonalIcon(
                                onPressed: widget.roamBusy
                                    ? null
                                    : widget.onToggleRoam,
                                icon: const Icon(Icons.toys_outlined, size: 18),
                                label: const Text('自由模式'),
                              ),
                      ),
                    ),
                    const SizedBox(width: Spacing.sm),
                  ],
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () => setState(() => _open = !_open),
                      icon: Icon(
                        _open
                            ? Icons.keyboard_arrow_down
                            : Icons.sports_esports_outlined,
                        size: 18,
                      ),
                      label: const Text('控制'),
                    ),
                  ),
                ],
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
                            child: widget.showGimbal
                                ? Row(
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
                                  )
                                : Center(child: _directionPad()),
                          ),
                          _motionRows(),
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

  Widget _motionRows() {
    final split = (drawerMotions.length + 1) ~/ 2;
    final rows = [
      drawerMotions.sublist(0, split),
      drawerMotions.sublist(split),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const SizedBox(height: 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < rows[r].length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  ActionChip(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text(robotLabel(rows[r][i])),
                    onPressed: _onPressed(rows[r][i]),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
