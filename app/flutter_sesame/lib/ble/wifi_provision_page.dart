import 'package:flutter/material.dart';

import '../ui/ui.dart';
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
          _error = '加密连接失败：${_describe(error)}';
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
        _toast('已连接 $ssid');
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
            decoration: const InputDecoration(labelText: '网络名称'),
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
      _toast('已忘记');
    } catch (error) {
      if (mounted) setState(() => _error = '操作失败：${_describe(error)}');
    }
  }

  void _toast(String message) => showToast(context, message);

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
                          ? theme.colorScheme.success
                          : theme.colorScheme.outline,
                    ),
                    title: Text(status?.label ?? '读取中…'),
                    subtitle: status?.state == WifiState.connected
                        ? Text(status!.ip)
                        : null,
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
                  ErrorBanner(
                    _error!,
                    actionLabel: _ble.supportsWifi && !_ble.wifiUnlocked
                        ? '重试'
                        : null,
                    onAction: _unlock,
                  ),
                // Only 2.4 GHz networks reach the ESP32, so only they show.
                const SectionHeader('2.4 GHz 网络'),
                for (final network in _networks)
                  ListTile(
                    leading: Icon(_signalIcon(network.rssi)),
                    title: Text(network.ssid),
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
                  title: const Text('其他网络'),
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
  Widget build(BuildContext context) => const EmptyState(
    icon: Icons.lock_outline,
    text: '正在加密连接…\n$pairingHint',
    busy: true,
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
        labelText: '密码',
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
