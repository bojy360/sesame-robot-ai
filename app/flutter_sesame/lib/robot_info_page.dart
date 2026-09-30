import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ble/ble_connect_page.dart';
import 'ble/ble_robot_controller.dart';
import 'ble/sesame_ble_protocol.dart';
import 'camera/camera_stream_page.dart';
import 'notice/wechat_notice.dart';
import 'ui/ui.dart';

/// Basic robot information: the Bluetooth link and the robot's Wi-Fi state
/// and IP address. Wi-Fi status is read over the encrypted provisioning
/// service, so the first visit may show the phone's pairing prompt.
class RobotInfoPage extends StatefulWidget {
  const RobotInfoPage({super.key, required this.ble});

  final BleRobotController ble;

  @override
  State<RobotInfoPage> createState() => _RobotInfoPageState();
}

class _RobotInfoPageState extends State<RobotInfoPage>
    with WidgetsBindingObserver {
  bool _loading = false;

  /// Notification access for WeChat reminders; `null` until checked.
  bool? _noticeAccess;
  String? _error;
  bool _wasConnected = false;

  BleRobotController get _ble => widget.ble;

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  @override
  void initState() {
    super.initState();
    _wasConnected = _ble.connected;
    _ble.addListener(_onBleChanged);
    if (_ble.connected) _refresh();
    if (WechatNoticeSource.supported) {
      WidgetsBinding.instance.addObserver(this);
      _checkNoticeAccess();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ble.removeListener(_onBleChanged);
    super.dispose();
  }

  /// Re-checks notification access on return from the system settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkNoticeAccess();
  }

  Future<void> _checkNoticeAccess() async {
    try {
      final granted = await WechatNoticeSource.accessGranted();
      if (mounted) setState(() => _noticeAccess = granted);
    } catch (error) {
      debugPrint('notification access check failed: $error');
    }
  }

  void _onBleChanged() {
    final connected = _ble.connected;
    if (connected && !_wasConnected) _refresh();
    _wasConnected = connected;
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    if (!_ble.supportsWifi) {
      setState(() => _error = '固件不支持，请更新');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _ble.refreshWifiStatus();
    } catch (error) {
      if (mounted) setState(() => _error = '读取失败：${_describe(error)}');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _copyIp(String ip) {
    Clipboard.setData(ClipboardData(text: ip));
    showToast(context, '已复制');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = _ble.connected;
    return Scaffold(
      appBar: AppBar(
        title: const Text('机器人信息'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: connected && !_loading ? _refresh : null,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: _loading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: ListView(
        children: [
          const SectionHeader('蓝牙'),
          ListTile(
            leading: Icon(
              connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
              color: connected
                  ? theme.colorScheme.success
                  : theme.colorScheme.outline,
            ),
            title: Text(connected ? _ble.deviceName : '未连接'),
            subtitle: connected && _ble.info['fw'] != null
                ? Text('固件 ${_ble.info['fw']}')
                : null,
            trailing: connected
                ? null
                : TextButton(
                    onPressed: () => Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => BleConnectPage(controller: _ble),
                      ),
                    ),
                    child: const Text('连接'),
                  ),
          ),
          if (WechatNoticeSource.supported) ...[
            const SectionHeader('提醒'),
            _WechatNoticeTile(
              access: _noticeAccess,
              firmwareSupported: !connected || _ble.supportsNotice,
            ),
          ],
          const SectionHeader('网络'),
          if (!connected)
            const ListTile(
              leading: Icon(Icons.wifi_off),
              title: Text('连接蓝牙后可查看'),
            )
          else ...[
            ValueListenableBuilder<WifiStatus?>(
              valueListenable: _ble.wifiStatus,
              builder: (context, status, _) =>
                  _WifiDetails(status: status, onCopyIp: _copyIp),
            ),
            if (_loading && _ble.wifiStatus.value == null)
              const ListTile(
                leading: Icon(Icons.pin_outlined),
                title: Text('读取中…'),
                subtitle: Text(pairingHint),
              ),
            if (_error != null) ErrorBanner(_error!),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('摄像头'),
              trailing: chevron,
              enabled: _ble.supportsWifi,
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => CameraStreamPage(ble: _ble)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WifiDetails extends StatelessWidget {
  const _WifiDetails({required this.status, required this.onCopyIp});

  final WifiStatus? status;
  final ValueChanged<String> onCopyIp;

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    if (status == null) return const SizedBox.shrink();
    final online = status.state == WifiState.connected;
    return Column(
      children: [
        ListTile(
          leading: Icon(
            online ? Icons.wifi : Icons.wifi_off,
            color: online
                ? Theme.of(context).colorScheme.success
                : Theme.of(context).colorScheme.outline,
          ),
          title: const Text('Wi-Fi'),
          trailing: Text(status.label),
        ),
        ListTile(
          leading: const Icon(Icons.lan_outlined),
          title: const Text('IP 地址'),
          trailing: online && status.ip.isNotEmpty
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(status.ip),
                    const SizedBox(width: Spacing.sm),
                    const Icon(Icons.copy, size: 18),
                  ],
                )
              : const Text('—'),
          onTap: online && status.ip.isNotEmpty
              ? () => onCopyIp(status.ip)
              : null,
        ),
        if (online)
          ListTile(
            leading: const Icon(Icons.signal_cellular_alt),
            title: const Text('信号'),
            trailing: Text('${status.rssi} dBm'),
          ),
      ],
    );
  }
}

/// WeChat reminders: messages appear on the robot's screen while the App
/// runs (foreground or background) and Bluetooth is connected.
class _WechatNoticeTile extends StatelessWidget {
  const _WechatNoticeTile({
    required this.access,
    required this.firmwareSupported,
  });

  final bool? access;
  final bool firmwareSupported;

  @override
  Widget build(BuildContext context) {
    final granted = access == true;
    final String state;
    if (!firmwareSupported) {
      state = '需更新固件';
    } else if (granted) {
      state = '已开启';
    } else {
      state = '未开启';
    }
    return ListTile(
      leading: Icon(
        granted ? Icons.notifications_active : Icons.notifications_off_outlined,
        color: granted && firmwareSupported
            ? Theme.of(context).colorScheme.success
            : null,
      ),
      title: const Text('微信消息'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Text(state), chevron],
      ),
      onTap: access == null ? null : WechatNoticeSource.openAccessSettings,
    );
  }
}
