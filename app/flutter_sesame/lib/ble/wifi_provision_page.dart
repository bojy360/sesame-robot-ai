import 'package:flutter/material.dart';

import 'ble_robot_controller.dart';
import 'sesame_ble_protocol.dart';

/// Provisions the robot's Wi-Fi over the encrypted BLE provisioning service.
class WifiProvisionPage extends StatefulWidget {
  const WifiProvisionPage({super.key, required this.controller});

  final BleRobotController controller;

  @override
  State<WifiProvisionPage> createState() => _WifiProvisionPageState();
}

class _WifiProvisionPageState extends State<WifiProvisionPage> {
  bool _unlocking = true;
  bool _scanning = false;
  String? _connecting;
  String? _error;
  List<WifiNetwork> _networks = const [];

  BleRobotController get _ble => widget.controller;

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  @override
  void initState() {
    super.initState();
    _ble.addListener(_onBleChanged);
    _unlock();
  }

  @override
  void dispose() {
    _ble.removeListener(_onBleChanged);
    super.dispose();
  }

  void _onBleChanged() {
    if (!_ble.connected && mounted) Navigator.pop(context);
  }

  Future<void> _unlock() async {
    setState(() {
      _unlocking = true;
      _error = null;
    });
    try {
      await _ble.unlockWifi();
      if (!mounted) return;
      setState(() => _unlocking = false);
      await _scan();
    } catch (error) {
      if (mounted) {
        setState(() {
          _unlocking = false;
          _error = '无法建立加密连接：${_describe(error)}';
        });
      }
    }
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final networks = await _ble.wifiScan();
      if (mounted) setState(() => _networks = networks);
    } catch (error) {
      if (mounted) setState(() => _error = '扫描失败：${_describe(error)}');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _connect(String ssid, {required bool secure}) async {
    final password = secure ? await _askPassword(ssid) : '';
    if (password == null || !mounted) return;
    setState(() {
      _connecting = ssid;
      _error = null;
    });
    try {
      final status = await _ble.wifiConnect(ssid, password);
      if (!mounted) return;
      if (status.state == WifiState.connected) {
        _toast('已连接 $ssid，机器人地址 ${status.ip}');
      } else {
        setState(() => _error = status.label);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '连接失败：${_describe(error)}');
    } finally {
      if (mounted) setState(() => _connecting = null);
    }
  }

  Future<void> _connectOther() async {
    final ssid = await showDialog<String>(
      context: context,
      builder: (context) {
        final field = TextEditingController();
        return AlertDialog(
          title: const Text('其他网络'),
          content: TextField(
            controller: field,
            autofocus: true,
            decoration: const InputDecoration(labelText: '网络名称（SSID）'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, field.text.trim()),
              child: const Text('下一步'),
            ),
          ],
        );
      },
    );
    if (ssid == null || ssid.isEmpty || !mounted) return;
    await _connect(ssid, secure: true);
  }

  Future<String?> _askPassword(String ssid) => showDialog<String>(
    context: context,
    builder: (context) => _PasswordDialog(ssid: ssid),
  );

  Future<void> _forget() async {
    try {
      await _ble.wifiForget();
      _toast('已清除机器人保存的 Wi-Fi');
    } catch (error) {
      if (mounted) setState(() => _error = '操作失败：${_describe(error)}');
    }
  }

  void _toast(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  static IconData _signalIcon(int rssi) => rssi >= -60
      ? Icons.network_wifi
      : rssi >= -75
      ? Icons.network_wifi_2_bar
      : Icons.network_wifi_1_bar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Wi-Fi 配网'),
        actions: [
          IconButton(
            tooltip: '重新扫描',
            onPressed: _unlocking || _scanning || _connecting != null
                ? null
                : _scan,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: _scanning || _connecting != null
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: _unlocking
          ? const _PairingHint()
          : ListView(
              children: [
                ValueListenableBuilder<WifiStatus?>(
                  valueListenable: _ble.wifiStatus,
                  builder: (context, status, _) => ListTile(
                    leading: Icon(
                      status?.state == WifiState.connected
                          ? Icons.wifi
                          : Icons.wifi_off,
                      color: status?.state == WifiState.connected
                          ? Colors.greenAccent
                          : theme.colorScheme.outline,
                    ),
                    title: Text(status?.label ?? '读取中…'),
                    subtitle: status?.state == WifiState.connected
                        ? Text('机器人地址 ${status!.ip} · 信号 ${status.rssi} dBm')
                        : const Text('机器人仅支持 2.4 GHz 网络'),
                    trailing:
                        status == null || status.state == WifiState.unconfigured
                        ? null
                        : TextButton(
                            onPressed: _connecting == null ? _forget : null,
                            child: const Text('忘记'),
                          ),
                  ),
                ),
                if (_error != null)
                  Card(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    color: theme.colorScheme.errorContainer,
                    child: ListTile(
                      leading: Icon(
                        Icons.error_outline,
                        color: theme.colorScheme.onErrorContainer,
                      ),
                      title: Text(
                        _error!,
                        style: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                      trailing: _ble.supportsWifi && !_ble.wifiUnlocked
                          ? TextButton(
                              onPressed: _unlock,
                              child: const Text('重试'),
                            )
                          : null,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    _scanning ? '正在扫描附近的网络…' : '选择要连接的网络',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                for (final network in _networks)
                  ListTile(
                    leading: Icon(_signalIcon(network.rssi)),
                    title: Text(network.ssid),
                    subtitle: Text('信号 ${network.rssi} dBm'),
                    trailing: _connecting == network.ssid
                        ? const SizedBox.square(
                            dimension: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(network.secure ? Icons.lock : Icons.lock_open),
                    enabled: _connecting == null,
                    onTap: () => _connect(network.ssid, secure: network.secure),
                  ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('其他网络…'),
                  enabled: _connecting == null,
                  onTap: _connectOther,
                ),
              ],
            ),
    );
  }
}

class _PairingHint extends StatelessWidget {
  const _PairingHint();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(32),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        CircularProgressIndicator(),
        SizedBox(height: 24),
        Text(
          '正在建立加密连接…\n\n首次配网时，手机会弹出蓝牙配对窗口，请输入机器人屏幕上显示的 6 位数字。',
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.ssid});

  final String ssid;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _field = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  bool get _valid => _field.text.length >= 8 && _field.text.length <= 63;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('连接 ${widget.ssid}'),
    content: TextField(
      controller: _field,
      autofocus: true,
      obscureText: _obscure,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: 'Wi-Fi 密码',
        helperText: '8–63 位',
        suffixIcon: IconButton(
          icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _valid ? () => Navigator.pop(context, _field.text) : null,
        child: const Text('连接'),
      ),
    ],
  );
}
