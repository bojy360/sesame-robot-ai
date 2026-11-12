import 'package:flutter/material.dart';

import '../ui/ui.dart';
import 'ble_robot_controller.dart';
import 'sesame_ble_protocol.dart';

IconData batteryIcon(BatteryStatus status) {
  if (status.stale) return Icons.battery_unknown;
  if (!status.present) return Icons.power;
  if (status.level == BatteryLevel.critical) return Icons.battery_alert;
  if (status.charge.charging) return Icons.battery_charging_full;
  const bars = [
    Icons.battery_0_bar,
    Icons.battery_1_bar,
    Icons.battery_2_bar,
    Icons.battery_3_bar,
    Icons.battery_4_bar,
    Icons.battery_5_bar,
    Icons.battery_6_bar,
    Icons.battery_full,
  ];
  return bars[(status.percent * (bars.length - 1) / 100).round()];
}

Color batteryColor(BuildContext context, BatteryStatus status) {
  final colors = Theme.of(context).colorScheme;
  if (status.stale) return colors.outline;
  if (status.present && status.level != BatteryLevel.ok) return colors.error;
  if (status.charge.charging || status.charge == ChargeState.done) {
    return colors.success;
  }
  return colors.onSurfaceVariant;
}

/// Battery icon and percentage for the app bar; empty until the robot
/// reports its battery.
class BatteryIndicator extends StatelessWidget {
  const BatteryIndicator({super.key, required this.ble});

  final BleRobotController ble;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<BatteryStatus?>(
    valueListenable: ble.battery,
    builder: (context, status, _) {
      if (status == null) return const SizedBox.shrink();
      final color = batteryColor(context, status);
      return Tooltip(
        message: '电池：${status.label}',
        child: Padding(
          padding: const EdgeInsets.only(left: Spacing.sm),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(batteryIcon(status), size: 20, color: color),
              if (status.present && !status.stale)
                Text(
                  '${status.percent}%',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: color),
                ),
            ],
          ),
        ),
      );
    },
  );
}
