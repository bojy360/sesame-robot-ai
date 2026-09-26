import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';
import 'face_library.dart';
import 'robot_model_view.dart';
import 'robot_pose.dart';

class ControlPage extends StatefulWidget {
  const ControlPage({super.key, required this.ble, this.active = true});

  final BleRobotController ble;

  /// Whether this tab is visible; the 3D view pauses otherwise.
  final bool active;
  @override
  State<ControlPage> createState() => _ControlPageState();
}

class _ControlPageState extends State<ControlPage> {
  BleRobotController get _ble => widget.ble;
  bool _connected = false, _busy = false;
  String _status = '未连接', _face = '—';

  @override
  void initState() {
    super.initState();
    _ble.addListener(_onBleChanged);
  }

  @override
  void dispose() {
    _ble.removeListener(_onBleChanged);
    super.dispose();
  }

  bool _wasBleConnected = false;

  /// The Bluetooth link is managed from the home page; mirror its state here.
  Future<void> _onBleChanged() async {
    final connected = _ble.connected;
    if (!mounted || connected == _wasBleConnected) return;
    _wasBleConnected = connected;
    setState(() {
      _connected = connected;
      _status = connected ? '已通过蓝牙连接 ${_ble.deviceName}' : '蓝牙已断开';
    });
    if (!connected) return;
    try {
      final status = await _ble.status();
      if (mounted) setState(() => _face = '${status['currentFace'] ?? '—'}');
    } catch (_) {
      // Status is informational; control still works.
    }
  }

  Future<void> _command(String command, {String? face}) async {
    setState(() => _busy = true);
    try {
      // All control goes over Bluetooth, connected from the home page.
      if (!_ble.connected) throw StateError('请先在首页左上角连接蓝牙');
      await _ble.control(command: command.isEmpty ? null : command, face: face);
      if (!mounted) return;
      setState(() {
        _connected = true;
        _status = command.isEmpty
            ? '表情：${robotLabel(face!)}'
            : '已发送：${robotLabel(command)}';
        if (face != null) _face = face;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          // A rejected BLE request does not mean the link is gone.
          _connected = _ble.connected;
          _status = '命令失败：${error is StateError ? error.message : error}';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _pickFace() async {
    final face = await showFacePicker(
      context,
      current: _face == '—' ? null : _face,
    );
    if (face != null && mounted && !_busy) await _command('', face: face);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('控制'), centerTitle: true),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            // Live 3D mirror of the robot while connected over Bluetooth.
            ListenableBuilder(
              listenable: _ble,
              builder: (context, _) => _ble.connected
                  ? SizedBox(
                      height: 240,
                      child: LiveRobotModel(
                        liveAngles: _ble.jointAngles,
                        fallbackAngles: standPose,
                        face: _face == '—' ? null : _face,
                        onScreenTap: _pickFace,
                        active: widget.active,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Text('遥控器', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 6),
            const Text('在首页左上角连接蓝牙后开始控制'),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: Icon(
                  _connected ? Icons.bluetooth_connected : Icons.bluetooth,
                  color: _connected ? Colors.greenAccent : Colors.orangeAccent,
                ),
                title: Text(_status),
                subtitle: Text(
                  '蓝牙 BLE · 当前表情：${_face == '—' ? _face : robotLabel(_face)}',
                ),
              ),
            ),
            const SizedBox(height: 22),
            Center(
              child: SizedBox(
                width: 250,
                height: 250,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    _arrow(
                      Icons.keyboard_arrow_up,
                      const Alignment(0, -1),
                      'forward',
                    ),
                    _arrow(Icons.arrow_back, const Alignment(-1, 0), 'left'),
                    _arrow(Icons.arrow_forward, const Alignment(1, 0), 'right'),
                    _arrow(
                      Icons.keyboard_arrow_down,
                      const Alignment(0, 1),
                      'backward',
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : () => _command('stand'),
                      icon: const Icon(Icons.accessibility_new),
                      label: const Text('站立'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
                foregroundColor: theme.colorScheme.onError,
                minimumSize: const Size.fromHeight(54),
              ),
              onPressed: _busy ? null : () => _command('stop'),
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('紧急停止'),
            ),
            const SizedBox(height: 26),
            Text('表情', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
            _faceChips([
              'stand',
              'walk',
              'wave',
              'dance',
              'cute',
              'shake',
              'rest',
              'dead',
            ]),
            const SizedBox(height: 20),
            const Text('安全提示：紧急停止会向机器人发送停止指令；若控制器、供电或机构异常，请直接断开伺服电源。'),
          ],
        ),
      ),
    );
  }

  Widget _arrow(IconData icon, Alignment alignment, String command) => Align(
    alignment: alignment,
    child: IconButton.filledTonal(
      onPressed: _busy ? null : () => _command(command),
      icon: Icon(icon, size: 34),
      style: IconButton.styleFrom(minimumSize: const Size(68, 68)),
    ),
  );
  Widget _faceChips(List<String> faces) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final face in faces)
        FilterChip(
          label: Text(robotLabel(face)),
          selected: _face == face,
          onSelected: (_) {
            if (!_busy) _command('', face: face);
          },
        ),
    ],
  );
}
