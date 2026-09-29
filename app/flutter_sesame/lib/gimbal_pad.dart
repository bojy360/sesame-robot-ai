import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';

/// Direction pad for the camera gimbal: hold an arrow to keep turning,
/// tap the middle to center it. Left/right turn the base (pan), up/down
/// tilt the camera.
class GimbalPad extends StatefulWidget {
  const GimbalPad({super.key, required this.ble, required this.onMessage});

  final BleRobotController ble;

  /// Reports an error to the user.
  final ValueChanged<String> onMessage;

  /// Degrees per step while an arrow is held; each step waits for the
  /// robot's response, so the speed follows the link.
  static const step = 3;

  /// Pause between steps while an arrow is held.
  static const stepInterval = Duration(milliseconds: 60);

  @override
  State<GimbalPad> createState() => _GimbalPadState();
}

class _GimbalPadState extends State<GimbalPad> {
  /// Direction of the held arrow, or null when none is held.
  ({int dpan, int dtilt})? _held;
  bool _moving = false;

  BleRobotController get _ble => widget.ble;

  bool _ready() {
    if (!_ble.connected) {
      widget.onMessage('请先点击左上角蓝牙图标连接机器人');
      return false;
    }
    if (!_ble.supportsGimbal) {
      widget.onMessage('当前固件不支持云台，请更新固件');
      return false;
    }
    return true;
  }

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  void _press(int dpan, int dtilt) {
    if (!_ready()) return;
    _held = (dpan: dpan, dtilt: dtilt);
    if (!_moving) _move();
  }

  void _release() => _held = null;

  /// Steps the gimbal until the arrow is released; a quick tap is one step.
  Future<void> _move() async {
    _moving = true;
    try {
      while (mounted && _ble.connected) {
        final held = _held;
        if (held == null) break;
        await _ble.gimbal(dpan: held.dpan, dtilt: held.dtilt);
        await Future<void>.delayed(GimbalPad.stepInterval);
      }
    } catch (error) {
      _held = null;
      if (mounted) widget.onMessage('云台转动失败：${_describe(error)}');
    } finally {
      _moving = false;
    }
  }

  Future<void> _center() async {
    if (!_ready()) return;
    try {
      await _ble.gimbal(pan: 90, tilt: 90);
    } catch (error) {
      if (mounted) widget.onMessage('云台回中失败：${_describe(error)}');
    }
  }

  @override
  void dispose() {
    _held = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 180,
    height: 180,
    child: Stack(
      alignment: Alignment.center,
      children: [
        _arrow(Icons.keyboard_arrow_up, const Alignment(0, -1), '云台向上', 0, 1),
        _arrow(Icons.keyboard_arrow_left, const Alignment(-1, 0), '云台向左', 1, 0),
        _arrow(
          Icons.keyboard_arrow_right,
          const Alignment(1, 0),
          '云台向右',
          -1,
          0,
        ),
        _arrow(Icons.keyboard_arrow_down, const Alignment(0, 1), '云台向下', 0, -1),
        IconButton.filled(
          tooltip: '云台回中',
          onPressed: _center,
          icon: const Icon(Icons.videocam),
          style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
        ),
      ],
    ),
  );

  /// Raw pointer events so holding works without competing with the
  /// button's own tap handling; the button only draws the ripple.
  Widget _arrow(
    IconData icon,
    Alignment alignment,
    String label,
    int pan,
    int tilt,
  ) => Align(
    alignment: alignment,
    // No tooltip: it would pop up while an arrow is held.
    child: Listener(
      onPointerDown: (_) => _press(pan * GimbalPad.step, tilt * GimbalPad.step),
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: IconButton.filledTonal(
        onPressed: () {},
        icon: Icon(icon, size: 32, semanticLabel: label),
        style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
      ),
    ),
  );
}
