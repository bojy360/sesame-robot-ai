import 'package:flutter/foundation.dart';

import '../data/app_database.dart';

/// Whether the user's robot is the standard motion-only version or the
/// camera-gimbal version. Controls whether camera and gimbal UI are shown.
enum RobotMode {
  motion('motion', '动作模式'),
  gimbal('gimbal', '云台模式');

  const RobotMode(this.wire, this.label);

  final String wire;
  final String label;

  bool get isGimbal => this == RobotMode.gimbal;

  static RobotMode parse(Object? value) =>
      values.where((mode) => mode.wire == value).firstOrNull ??
      RobotMode.motion;
}

/// Persists the selected [RobotMode] locally; defaults to [RobotMode.motion]
/// on a fresh install.
class RobotModeStore extends ValueNotifier<RobotMode> {
  RobotModeStore._() : super(RobotMode.motion);

  static final shared = RobotModeStore._();

  static const settingKey = 'robot_mode_v1';

  Future<void> load() async {
    try {
      final saved = await AppDatabase.shared.setting(settingKey);
      value = RobotMode.parse(saved);
    } catch (error) {
      debugPrint('RobotModeStore: $error');
    }
  }

  Future<void> setMode(RobotMode mode) async {
    if (value == mode) return;
    value = mode;
    try {
      await AppDatabase.shared.setSetting(settingKey, mode.wire);
    } catch (error) {
      debugPrint('RobotModeStore save: $error');
    }
  }
}
