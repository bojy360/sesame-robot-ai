import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'art/art_sync.dart';
import 'ble/battery_indicator.dart';
import 'ble/ble_connect_page.dart';
import 'ble/ble_robot_controller.dart';
import 'ble/sesame_ble_protocol.dart';
import 'ble/wifi_provision_page.dart';
import 'camera/camera_ota.dart';
import 'camera/camera_ota_page.dart';
import 'camera/camera_stream_page.dart';
import 'ota/robot_ota.dart';
import 'ota/robot_ota_page.dart';
import 'settings/robot_mode.dart';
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

class _RobotInfoPageState extends State<RobotInfoPage> {
  bool _loading = false;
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
    unawaited(RobotOtaStore.shared.load());
    if (_ble.connected) {
      _refresh();
      _refreshBattery();
    }
  }

  @override
  void dispose() {
    _ble.removeListener(_onBleChanged);
    super.dispose();
  }

  void _onBleChanged() {
    final connected = _ble.connected;
    if (connected && !_wasConnected) {
      _refresh();
      _refreshBattery();
    }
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

  Future<void> _refreshBattery() async {
    if (!_ble.supportsBattery) return;
    try {
      await _ble.refreshBattery();
    } catch (error) {
      debugPrint('battery read failed: $error');
    }
  }

  void _copyIp(String ip) {
    Clipboard.setData(ClipboardData(text: ip));
    showToast(context, '已复制');
  }

  Future<void> _openWifiProvision() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => WifiProvisionPage(controller: _ble)),
    );
    if (mounted && _ble.connected) _refresh();
  }

  static String _formatVersion(String version) {
    final trimmed = version.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.startsWith('v') || trimmed.startsWith('V')
        ? trimmed
        : 'v$trimmed';
  }

  Future<void> _confirmRobotOta(BundledFirmwareInfo bundled) async {
    final current = _ble.firmwareVersion ?? '';
    final notes = bundled.notes.isNotEmpty ? '\n${bundled.notes}' : '';
    final ok = await confirmAction(
      context,
      title: '升级固件？',
      message:
          '版本 ${_formatVersion(current)} → ${_formatVersion(bundled.version)}$notes\n\n升级期间请保持电量充足，勿关闭 App 或断电',
      confirm: '立即升级',
    );
    if (!ok || !mounted) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RobotOtaPage(ble: _ble, target: bundled, currentVersion: current),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = _ble.connected;
    final showGimbal = RobotModeStore.shared.value.isGimbal;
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
                : !connected && _ble.autoConnecting
                ? const Text('自动连接中…')
                : null,
            trailing: connected
                ? OutlinedButton(
                    onPressed: () => _ble.disconnect(manual: true),
                    child: const Text('断开'),
                  )
                : TextButton(
                    onPressed: () => Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => BleConnectPage(controller: _ble),
                      ),
                    ),
                    child: const Text('连接'),
                  ),
            onTap: connected
                ? () => Navigator.push<bool>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => BleConnectPage(controller: _ble),
                    ),
                  )
                : null,
          ),
          if (connected && _ble.supportsOta)
            ListenableBuilder(
              listenable: RobotOtaStore.shared,
              builder: (context, _) {
                final bundled = RobotOtaStore.shared.info;
                final hasUpdate = RobotOtaStore.shared.hasUpdate(_ble);
                final current = _ble.firmwareVersion ?? '';
                return ListTile(
                  leading: Badge(
                    isLabelVisible: hasUpdate,
                    child: const Icon(Icons.system_update_outlined),
                  ),
                  title: const Text('固件升级'),
                  trailing: hasUpdate && bundled != null
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${_formatVersion(current)} → ${_formatVersion(bundled.version)}',
                            ),
                            chevron,
                          ],
                        )
                      : Text(
                          current.isNotEmpty
                              ? '${_formatVersion(current)} · 已是最新'
                              : '已是最新',
                        ),
                  onTap: hasUpdate && bundled != null
                      ? () => _confirmRobotOta(bundled)
                      : null,
                );
              },
            ),
          if (connected && _ble.supportsArt)
            ListenableBuilder(
              listenable: ArtSync.shared,
              builder: (context, _) {
                final sync = ArtSync.shared;
                return Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        sync.phase == ArtSyncPhase.synced
                            ? Icons.check_circle_outline
                            : Icons.inventory_2_outlined,
                        color: sync.phase == ArtSyncPhase.synced
                            ? theme.colorScheme.success
                            : sync.phase == ArtSyncPhase.failed
                            ? theme.colorScheme.error
                            : null,
                      ),
                      title: const Text('系统资源'),
                      subtitle:
                          sync.phase == ArtSyncPhase.failed &&
                              sync.error != null
                          ? Text(
                              sync.error!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      trailing: Text(sync.statusLabel),
                      onTap: sync.busy
                          ? null
                          : () => ArtSync.shared.syncIfNeeded(_ble),
                    ),
                    if (sync.phase == ArtSyncPhase.syncing)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Spacing.lg,
                          0,
                          Spacing.lg,
                          Spacing.sm,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(Radii.sm),
                          child: LinearProgressIndicator(
                            value: sync.progress,
                            minHeight: 6,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          if (connected && _ble.supportsBattery) ...[
            const SectionHeader(
              '电池',
              trailing: InfoButton(
                title: '电池',
                text:
                    '电量按电池静置电压估算，走动时会有起伏。'
                    '电量过低时机器人会关闭全部舵机并拒绝动作，充一会儿电后自动恢复。'
                    '关着电源开关也能用 USB-C 充电。',
              ),
            ),
            ValueListenableBuilder<BatteryStatus?>(
              valueListenable: _ble.battery,
              builder: (context, status, _) => status == null
                  ? const ListTile(
                      leading: Icon(Icons.battery_unknown),
                      title: Text('读取中…'),
                    )
                  : _BatteryDetails(status: status),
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
              builder: (context, status, _) => _WifiDetails(
                status: status,
                loading: _loading,
                onCopyIp: _copyIp,
                onConfigure: _ble.supportsWifi ? _openWifiProvision : null,
              ),
            ),
            if (showGimbal)
              ValueListenableBuilder<WifiStatus?>(
                valueListenable: _ble.wifiStatus,
                builder: (context, status, _) => status?.cameraIp == null
                    ? const SizedBox.shrink()
                    : _CameraModuleDetails(
                        ble: _ble,
                        status: status!,
                        onCopyIp: _copyIp,
                      ),
              ),
            if (_loading && _ble.wifiStatus.value == null)
              const ListTile(
                leading: Icon(Icons.pin_outlined),
                title: Text('读取中…'),
                subtitle: Text(pairingHint),
              ),
            if (_error != null) ErrorBanner(_error!),
            if (showGimbal)
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: const Text('摄像头'),
                trailing: chevron,
                enabled: _ble.supportsWifi,
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CameraStreamPage(ble: _ble),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _WifiDetails extends StatelessWidget {
  const _WifiDetails({
    required this.status,
    required this.loading,
    required this.onCopyIp,
    this.onConfigure,
  });

  final WifiStatus? status;
  final bool loading;
  final ValueChanged<String> onCopyIp;
  final VoidCallback? onConfigure;

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    if (status == null) {
      if (loading || onConfigure == null) return const SizedBox.shrink();
      return ListTile(
        leading: const Icon(Icons.wifi),
        title: const Text('Wi-Fi 配网'),
        trailing: chevron,
        onTap: onConfigure,
      );
    }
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
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [Text(status.label), if (onConfigure != null) chevron],
          ),
          onTap: onConfigure,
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

/// ESP32-CAM camera module (firmware with `camIp`): whether the robot hears
/// it, whether it joined Wi-Fi, and whether this phone can reach it.
class _CameraModuleDetails extends StatefulWidget {
  const _CameraModuleDetails({
    required this.ble,
    required this.status,
    required this.onCopyIp,
  });

  final BleRobotController ble;
  final WifiStatus status;
  final ValueChanged<String> onCopyIp;

  @override
  State<_CameraModuleDetails> createState() => _CameraModuleDetailsState();
}

enum _Reach { unknown, checking, ok, failed }

class _CameraModuleDetailsState extends State<_CameraModuleDetails> {
  _Reach _reach = _Reach.unknown;
  int _probe = 0;

  /// The module's firmware version once it answered `/status`.
  String? _version;

  String get _ip => widget.status.cameraIp ?? '';

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(_CameraModuleDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Every status refresh re-checks, so the refresh button covers it too.
    if (oldWidget.status != widget.status) _check();
  }

  Future<void> _check() async {
    final ip = _ip;
    final probe = ++_probe;
    if (ip.isEmpty) {
      setState(() => _reach = _Reach.unknown);
      return;
    }
    setState(() => _reach = _Reach.checking);
    final status = await fetchCameraModuleStatus(ip);
    if (mounted && probe == _probe) {
      setState(() {
        _reach = status != null ? _Reach.ok : _Reach.failed;
        _version = status?.version ?? _version;
      });
    }
  }

  Future<void> _openUpdate() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CameraOtaPage(ble: widget.ble, host: _ip, currentVersion: _version),
      ),
    );
    if (mounted) _check();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = widget.status;
    final link = status.cameraLink;
    final wifi = link ? status.cameraWifi : WifiState.unknown;
    final wifiOk = wifi == WifiState.connected;
    Icon icon(IconData data, bool ok) =>
        Icon(data, color: ok ? colors.success : colors.outline);

    return Column(
      children: [
        const SectionHeader('ESP32-CAM 摄像头'),
        ListTile(
          leading: icon(link ? Icons.link : Icons.link_off, link),
          title: const Text('主从连接'),
          subtitle: link ? null : const Text('检查模块供电和两边的配对密钥'),
          trailing: Text(link ? '已建立' : '未建立'),
        ),
        ListTile(
          leading: icon(wifiOk ? Icons.wifi : Icons.wifi_off, wifiOk),
          title: const Text('模块 Wi-Fi'),
          subtitle: switch (wifi) {
            WifiState.unconfigured => const Text('机器人联网后会自动下发'),
            WifiState.failed => const Text('需 2.4 GHz 网络且信号足够'),
            _ => null,
          },
          trailing: Text(switch (wifi) {
            WifiState.connected => '已连接 · ${status.cameraRssi} dBm',
            WifiState.connecting || WifiState.disconnected => '正在连接…',
            WifiState.failed => '连接失败',
            WifiState.unconfigured => '等待配网',
            WifiState.unknown => '—',
          }),
        ),
        ListTile(
          leading: const Icon(Icons.lan_outlined),
          title: const Text('模块 IP'),
          trailing: _ip.isNotEmpty
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_ip),
                    const SizedBox(width: Spacing.sm),
                    const Icon(Icons.copy, size: 18),
                  ],
                )
              : const Text('—'),
          onTap: _ip.isNotEmpty ? () => widget.onCopyIp(_ip) : null,
        ),
        ListTile(
          leading: icon(Icons.smartphone, _reach == _Reach.ok),
          title: const Text('App 访问'),
          subtitle: _reach == _Reach.failed
              ? const Text('手机需和模块连同一个 Wi-Fi，点按重试')
              : null,
          trailing: switch (_reach) {
            _Reach.checking => const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            _Reach.ok => const Text('可以访问'),
            _Reach.failed => const Text('无法访问'),
            _Reach.unknown => const Text('—'),
          },
          onTap: _ip.isNotEmpty && _reach != _Reach.checking ? _check : null,
        ),
        ListTile(
          leading: const Icon(Icons.system_update_outlined),
          title: const Text('固件升级'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [Text(_version ?? '—'), chevron],
          ),
          // Needs the module on the LAN; its old firmware has no /ota yet.
          onTap: _reach == _Reach.ok ? _openUpdate : null,
        ),
      ],
    );
  }
}

class _BatteryDetails extends StatelessWidget {
  const _BatteryDetails({required this.status});

  final BatteryStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        ListTile(
          leading: Icon(
            batteryIcon(status),
            color: batteryColor(context, status),
          ),
          title: Text(status.label),
          trailing: status.present && !status.stale
              ? Text(status.voltageLabel, style: theme.textTheme.bodySmall)
              : null,
        ),
        if (status.present && !status.stale)
          ListTile(
            leading: const Icon(Icons.bolt_outlined),
            title: const Text('电流'),
            trailing: Text(
              status.currentLabel,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ListTile(
          leading: Icon(status.usb ? Icons.usb : Icons.usb_off),
          title: const Text('USB-C'),
          trailing: Text(
            status.usb ? '已接入' : '未接入',
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (status.level == BatteryLevel.critical)
          const ErrorBanner('电量过低，舵机已关闭，请先充电'),
        if (status.faults != 0)
          ErrorBanner(
            '充电芯片报故障：0x${status.faults.toRadixString(16).padLeft(4, '0')}',
          ),
      ],
    );
  }
}
