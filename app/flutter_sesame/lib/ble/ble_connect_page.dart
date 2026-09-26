import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import 'ble_robot_controller.dart';
import 'wifi_provision_page.dart';

/// Scans for Sesame robots and connects to the one the user picks.
/// Pops with `true` after a successful connection.
class BleConnectPage extends StatefulWidget {
  const BleConnectPage({super.key, required this.controller});

  final BleRobotController controller;

  @override
  State<BleConnectPage> createState() => _BleConnectPageState();
}

class _BleConnectPageState extends State<BleConnectPage> {
  StreamSubscription<List<ScanResult>>? _resultsSubscription;
  StreamSubscription<bool>? _scanningSubscription;
  List<ScanResult> _results = const [];
  bool _scanning = false;
  String? _connectingId;
  String? _error;

  BleRobotController get _ble => widget.controller;

  @override
  void initState() {
    super.initState();
    _resultsSubscription = FlutterBluePlus.onScanResults.listen((results) {
      if (mounted) setState(() => _results = results);
    });
    _scanningSubscription = FlutterBluePlus.isScanning.listen((scanning) {
      if (mounted) setState(() => _scanning = scanning);
    });
    _ble.addListener(_onBleChanged);
    if (!_ble.connected) _scan();
  }

  @override
  void dispose() {
    _ble.removeListener(_onBleChanged);
    _resultsSubscription?.cancel();
    _scanningSubscription?.cancel();
    if (FlutterBluePlus.isScanningNow) FlutterBluePlus.stopScan();
    super.dispose();
  }

  void _onBleChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _scan() async {
    setState(() {
      _error = null;
      _results = const [];
    });
    try {
      await _ble.startScan();
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    }
  }

  Future<void> _connect(ScanResult result) async {
    setState(() {
      _connectingId = result.device.remoteId.str;
      _error = null;
    });
    try {
      await _ble.connect(result.device);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = '连接失败：${_describe(error)}');
      }
    } finally {
      if (mounted) setState(() => _connectingId = null);
    }
  }

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = _ble.connected;
    final results =
        _results
            .where((r) => r.device.remoteId != _ble.device?.remoteId)
            .toList()
          ..sort((a, b) => b.rssi.compareTo(a.rssi));
    return Scaffold(
      appBar: AppBar(
        title: const Text('蓝牙连接'),
        actions: [
          if (_scanning)
            IconButton(
              tooltip: '停止扫描',
              onPressed: _ble.stopScan,
              icon: const Icon(Icons.stop),
            )
          else
            IconButton(
              tooltip: '重新扫描',
              onPressed: _connectingId == null ? _scan : null,
              icon: const Icon(Icons.refresh),
            ),
        ],
        bottom: _scanning
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (connected) ...[
            _SectionTitle('已连接'),
            ListTile(
              leading: const Icon(
                Icons.bluetooth_connected,
                color: Colors.greenAccent,
              ),
              title: Text(_ble.deviceName),
              subtitle: Text(
                '固件 ${_ble.info['fw'] ?? '—'} · ${_ble.device!.remoteId.str}',
              ),
              trailing: OutlinedButton(
                onPressed: _ble.disconnect,
                child: const Text('断开'),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.wifi),
              title: const Text('Wi-Fi 配网'),
              subtitle: Text(
                _ble.supportsWifi ? '通过加密蓝牙把家里的 Wi-Fi 告诉机器人' : '当前固件不支持，请更新固件',
              ),
              trailing: const Icon(Icons.chevron_right),
              enabled: _ble.supportsWifi,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => WifiProvisionPage(controller: _ble),
                ),
              ),
            ),
          ],
          if (_error != null)
            Card(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              color: theme.colorScheme.errorContainer,
              child: ListTile(
                leading: Icon(
                  Icons.error_outline,
                  color: theme.colorScheme.onErrorContainer,
                ),
                title: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
                trailing: _error!.contains('系统设置')
                    ? TextButton(
                        onPressed: openAppSettings,
                        child: const Text('去设置'),
                      )
                    : null,
              ),
            ),
          _SectionTitle(_scanning ? '正在扫描附近的机器人…' : '附近的机器人'),
          if (results.isEmpty && !_scanning)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                '未发现 Sesame 机器人。\n请确认机器人已上电、已烧录支持 BLE 的固件，且没有被其他手机连接，然后点击右上角重新扫描。',
                textAlign: TextAlign.center,
              ),
            ),
          for (final result in results)
            ListTile(
              leading: const Icon(Icons.smart_toy_outlined),
              title: Text(BleRobotController.displayName(result.device)),
              subtitle: Text(
                '${result.device.remoteId.str} · 信号 ${result.rssi} dBm',
              ),
              trailing: _connectingId == result.device.remoteId.str
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FilledButton.tonal(
                      onPressed: _connectingId == null
                          ? () => _connect(result)
                          : null,
                      child: const Text('连接'),
                    ),
              onTap: _connectingId == null ? () => _connect(result) : null,
            ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}
