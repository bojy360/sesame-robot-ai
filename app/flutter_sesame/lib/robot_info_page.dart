import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ble/ble_connect_page.dart';
import 'ble/ble_robot_controller.dart';
import 'ble/sesame_ble_protocol.dart';
import 'camera/camera_stream_page.dart';
import 'notice/wechat_notice.dart';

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
      setState(() => _error = '当前固件不支持读取网络状态，请更新固件');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _ble.refreshWifiStatus();
    } catch (error) {
      if (mounted) setState(() => _error = '读取网络状态失败：${_describe(error)}');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _copyIp(String ip) {
    Clipboard.setData(ClipboardData(text: ip));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已复制 $ip')));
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
          _SectionTitle('蓝牙'),
          ListTile(
            leading: Icon(
              connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
              color: connected ? Colors.greenAccent : theme.colorScheme.outline,
            ),
            title: Text(connected ? '已连接 ${_ble.deviceName}' : '未连接'),
            subtitle: connected && _ble.info['fw'] != null
                ? Text('固件版本 ${_ble.info['fw']}')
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
            _SectionTitle('提醒'),
            _WechatNoticeTile(
              access: _noticeAccess,
              firmwareSupported: !connected || _ble.supportsNotice,
            ),
          ],
          _SectionTitle('网络'),
          if (!connected)
            const ListTile(
              leading: Icon(Icons.wifi_off),
              title: Text('连接蓝牙后才能读取机器人的网络状态'),
            )
          else ...[
            ValueListenableBuilder<WifiStatus?>(
              valueListenable: _ble.wifiStatus,
              builder: (context, status, _) =>
                  _WifiDetails(status: status, onCopyIp: _copyIp),
            ),
            if (_loading && _ble.wifiStatus.value == null)
              const ListTile(
                title: Text('正在读取…'),
                subtitle: Text('首次读取时，手机会弹出蓝牙配对窗口，请输入机器人屏幕上显示的 6 位数字。'),
              ),
            if (_error != null)
              ListTile(
                leading: Icon(
                  Icons.error_outline,
                  color: theme.colorScheme.error,
                ),
                title: Text(_error!),
              ),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('摄像头画面'),
              subtitle: const Text('手机需与机器人连接同一个 Wi-Fi'),
              trailing: const Icon(Icons.chevron_right),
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
                ? Colors.greenAccent
                : Theme.of(context).colorScheme.outline,
          ),
          title: const Text('连接状态'),
          subtitle: Text(status.label),
        ),
        ListTile(
          leading: const Icon(Icons.lan_outlined),
          title: const Text('IP 地址'),
          subtitle: Text(online && status.ip.isNotEmpty ? status.ip : '—'),
          trailing: online && status.ip.isNotEmpty
              ? IconButton(
                  tooltip: '复制 IP',
                  icon: const Icon(Icons.copy),
                  onPressed: () => onCopyIp(status.ip),
                )
              : null,
        ),
        if (online)
          ListTile(
            leading: const Icon(Icons.signal_cellular_alt),
            title: const Text('信号强度'),
            subtitle: Text('${status.rssi} dBm'),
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
    final String subtitle;
    if (!firmwareSupported) {
      subtitle = '机器人固件不支持消息提醒，请更新固件';
    } else if (granted) {
      subtitle =
          '已开启：蓝牙连接期间，新微信消息会显示在机器人屏幕上，机器人晃一晃提醒你。'
          '请保持 App 在后台运行（不要从多任务中划掉）。点击可关闭。';
    } else {
      subtitle = '点击授予“通知使用权”。消息只经蓝牙发给机器人显示，不会上传或保存。';
    }
    return ListTile(
      leading: Icon(
        granted ? Icons.notifications_active : Icons.notifications_off_outlined,
        color: granted && firmwareSupported ? Colors.greenAccent : null,
      ),
      title: const Text('微信消息提醒'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: access == null ? null : WechatNoticeSource.openAccessSettings,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}
