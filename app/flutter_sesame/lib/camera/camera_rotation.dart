import 'package:flutter/foundation.dart';

import '../data/app_database.dart';

/// Clockwise quarter turns (0-3) that make the robot camera's frames
/// upright, e.g. for a module mounted sideways on the gimbal. The camera
/// page's rotate button changes it; it is saved in the app database and
/// applied wherever the robot's frames are shown or recognized.
class CameraRotation extends ValueNotifier<int> {
  CameraRotation._() : super(0);

  static final shared = CameraRotation._();

  static const _key = 'camera_quarter_turns';

  Future<void>? _loading;

  /// [value] in degrees, for the native recognizers.
  int get degrees => value * 90;

  /// Reads the saved rotation; later calls return the same future.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final saved = int.tryParse(await AppDatabase.shared.setting(_key) ?? '');
      if (saved != null) value = saved % 4;
    } catch (_) {
      // Keep the default.
    }
  }

  /// Turns the picture another 90 degrees clockwise and saves it.
  Future<void> rotate() async {
    value = (value + 1) % 4;
    await AppDatabase.shared.setSetting(_key, '$value');
  }
}
