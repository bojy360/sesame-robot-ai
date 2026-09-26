import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'ble/ble_connect_page.dart';
import 'ble/ble_robot_controller.dart';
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
  final _address = TextEditingController(text: 'http://192.168.4.1');
  BleRobotController get _ble => widget.ble;
  bool _connected = false, _busy = false;
  String _status = '未连接', _face = '—';

  bool get _usingBle => _ble.connected;

  @override
  void initState() {
    super.initState();
    _ble.addListener(_onBleChanged);
  }

  @override
  void dispose() {
    _address.dispose();
    _ble.removeListener(_onBleChanged);
    super.dispose();
  }

  void _onBleChanged() {
    if (!mounted || _ble.connected) return;
    setState(() {
      _connected = false;
      _status = '蓝牙已断开';
    });
  }

  Future<void> _openBle() async {
    final connected = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => BleConnectPage(controller: _ble)),
    );
    if (!mounted) return;
    if (connected == true || _ble.connected) {
      setState(() {
        _connected = true;
        _status = '已通过蓝牙连接 ${_ble.deviceName}';
      });
      try {
        final status = await _ble.status();
        if (mounted) setState(() => _face = '${status['currentFace'] ?? '—'}');
      } catch (_) {
        // Status is informational; control still works.
      }
    } else {
      setState(() {
        _connected = false;
        _status = '未连接';
      });
    }
  }

  Uri _url(String path) {
    var host = _address.text.trim();
    if (!host.startsWith('http://') && !host.startsWith('https://')) {
      host = 'http://$host';
    }
    return Uri.parse(host).resolve(path);
  }

  Future<void> _check() async {
    setState(() => _busy = true);
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 4);
      final response = await (await client.getUrl(
        _url('/api/status'),
      )).close().timeout(const Duration(seconds: 5));
      final body = await utf8.decoder.bind(response).join();
      client.close();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final data = jsonDecode(body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _connected = true;
        _status = '已连接 · ${data['currentCommand'] ?? '待命'}';
        _face = '${data['currentFace'] ?? '—'}';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _connected = false;
          _status = '无法连接，请确认已连接 Sesame-Controller 热点';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _command(String command, {String? face}) async {
    setState(() => _busy = true);
    try {
      if (_usingBle) {
        await _ble.control(
          command: command.isEmpty ? null : command,
          face: face,
        );
        if (!mounted) return;
        setState(() {
          _connected = true;
          _status = command.isEmpty ? '蓝牙表情：$face' : '蓝牙已发送：${_label(command)}';
          if (face != null) _face = face;
        });
        return;
      }
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 4);
      late HttpClientResponse response;
      if (command.isNotEmpty) {
        // Keep movement control identical to the bundled H5 controller.
        final parameters = command == 'stop'
            ? {'stop': '1'}
            : const {'forward', 'backward', 'left', 'right'}.contains(command)
            ? {'go': command}
            : {'pose': command};
        response = await (await client.getUrl(
          _url('/cmd').replace(queryParameters: parameters),
        )).close().timeout(const Duration(seconds: 5));
      } else {
        // Face-only updates are not exposed in H5, so use the dedicated API.
        final payload = utf8.encode(jsonEncode({'face': face}));
        final request = await client.postUrl(_url('/api/command'));
        request.headers.contentType = ContentType.json;
        request.contentLength = payload.length;
        request.add(payload);
        response = await request.close().timeout(const Duration(seconds: 5));
      }
      final body = await utf8.decoder.bind(response).join();
      client.close();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}: $body');
      }
      if (!mounted) return;
      setState(() {
        _connected = true;
        _status = command.isEmpty ? '表情：$face' : '已发送：${_label(command)}';
        if (face != null) {
          _face = face;
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          // A rejected BLE request does not mean the link is gone.
          _connected = _usingBle;
          _status = '命令失败：${error is StateError ? error.message : error}';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('控制'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: '蓝牙连接',
            icon: Icon(_usingBle ? Icons.bluetooth_connected : Icons.bluetooth),
            onPressed: _busy ? null : _openBle,
          ),
        ],
      ),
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
                        active: widget.active,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Text('遥控器', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 6),
            const Text('连接机器人 Wi-Fi，或点击右上角蓝牙图标连接后开始控制'),
            const SizedBox(height: 18),
            TextField(
              controller: _address,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: '机器人地址',
                hintText: 'http://192.168.4.1',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: '检测连接',
                  onPressed: _busy ? null : _check,
                  icon: const Icon(Icons.wifi_find),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: Icon(
                  _connected ? Icons.wifi : Icons.wifi_off,
                  color: _connected ? Colors.greenAccent : Colors.orangeAccent,
                ),
                title: Text(_status),
                subtitle: Text(
                  '${_usingBle ? '蓝牙 BLE' : 'Wi-Fi HTTP'} · 当前表情：$_face',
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
            Text('动作', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
            _chips([
              'rest',
              'wave',
              'dance',
              'swim',
              'point',
              'pushup',
              'bow',
              'cute',
              'shake',
              'shrug',
              'crab',
              'worm',
              'freaky',
              'dead',
            ], false),
            const SizedBox(height: 26),
            Text('表情', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
            _chips([
              'stand',
              'walk',
              'wave',
              'dance',
              'cute',
              'shake',
              'rest',
              'dead',
            ], true),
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
  Widget _chips(List<String> items, bool faces) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: items
        .map(
          (item) => faces
              ? FilterChip(
                  label: Text(_label(item)),
                  selected: _face == item,
                  onSelected: (_) {
                    if (!_busy) _command('', face: item);
                  },
                )
              : ActionChip(
                  label: Text(_label(item)),
                  onPressed: _busy ? null : () => _command(item),
                ),
        )
        .toList(),
  );
  String _label(String v) =>
      const {
        'forward': '前进',
        'backward': '后退',
        'left': '左转',
        'right': '右转',
        'wave': '挥手',
        'dance': '跳舞',
        'swim': '游泳',
        'point': '指向',
        'pushup': '俯卧撑',
        'bow': '鞠躬',
        'cute': '卖萌',
        'shake': '摇摆',
        'shrug': '耸肩',
        'crab': '横走',
        'worm': '蠕动',
        'freaky': '怪诞',
        'dead': '躺倒',
        'stand': '站立',
        'walk': '走路',
        'rest': '休息',
      }[v] ??
      v;
}
