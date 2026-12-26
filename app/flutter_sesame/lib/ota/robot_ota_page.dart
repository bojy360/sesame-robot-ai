import 'dart:async';

import 'package:flutter/material.dart';

import '../ble/ble_robot_controller.dart';
import '../ui/ui.dart';
import 'robot_ota.dart';

/// Progress page for upgrading the robot's ESP32 firmware over BLE using the
/// image bundled inside the App.
class RobotOtaPage extends StatefulWidget {
  const RobotOtaPage({
    super.key,
    required this.ble,
    required this.target,
    required this.currentVersion,
  });

  final BleRobotController ble;
  final BundledFirmwareInfo target;
  final String currentVersion;

  @override
  State<RobotOtaPage> createState() => _RobotOtaPageState();
}

class _RobotOtaPageState extends State<RobotOtaPage> {
  final _updater = RobotOtaUpdater();

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    _updater.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    try {
      final bytes = await RobotOtaStore.shared.loadBinary(widget.target);
      if (!mounted) return;
      await _updater.start(
        bytes,
        BleOtaTransport(widget.ble),
        ble: widget.ble,
        targetVersion: widget.target.version,
      );
    } catch (error) {
      debugPrint('Load bundled firmware failed: $error');
    }
  }

  static String _formatKb(int bytes) =>
      '${(bytes / 1024).toStringAsFixed(0)} KB';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListenableBuilder(
      listenable: _updater,
      builder: (context, _) {
        final phase = _updater.phase;
        final percent = (_updater.progress * 100).round();
        final speedKb = _updater.bytesPerSecond / 1024.0;
        return PopScope(
          canPop: !_updater.busy,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('固件升级'),
              automaticallyImplyLeading: !_updater.busy,
            ),
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Spacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(),
                    Icon(
                      switch (phase) {
                        RobotOtaPhase.done => Icons.check_circle_outline,
                        RobotOtaPhase.failed => Icons.error_outline,
                        _ => Icons.system_update_outlined,
                      },
                      size: 64,
                      color: switch (phase) {
                        RobotOtaPhase.done => colors.success,
                        RobotOtaPhase.failed => colors.error,
                        _ => colors.primary,
                      },
                    ),
                    const SizedBox(height: Spacing.lg),
                    Text(
                      _updater.statusLabel,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: Spacing.xs),
                    Text(
                      'v${widget.currentVersion} → v${widget.target.version}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: Spacing.xl),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.sm),
                      child: LinearProgressIndicator(
                        value:
                            phase == RobotOtaPhase.preparing ||
                                phase == RobotOtaPhase.committing ||
                                phase == RobotOtaPhase.rebooting
                            ? null
                            : phase == RobotOtaPhase.done
                            ? 1.0
                            : _updater.progress,
                        minHeight: 8,
                      ),
                    ),
                    const SizedBox(height: Spacing.sm),
                    if (phase == RobotOtaPhase.uploading)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '$percent% · ${_formatKb(_updater.sentBytes)} / ${_formatKb(_updater.totalBytes)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          if (speedKb > 0.1)
                            Text(
                              '${speedKb.toStringAsFixed(1)} KB/s',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      )
                    else if (_updater.busy)
                      Text(
                        '请保持靠近机器人，勿关闭 App 或断电',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    if (phase == RobotOtaPhase.failed &&
                        _updater.error != null) ...[
                      const SizedBox(height: Spacing.lg),
                      ErrorBanner(_updater.error!),
                    ],
                    const Spacer(),
                    if (phase == RobotOtaPhase.done)
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('完成'),
                      )
                    else if (phase == RobotOtaPhase.failed)
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('返回'),
                            ),
                          ),
                          const SizedBox(width: Spacing.md),
                          Expanded(
                            child: FilledButton(
                              onPressed: widget.ble.connected ? _run : null,
                              child: const Text('重试'),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
