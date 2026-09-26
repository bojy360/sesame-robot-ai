import 'dart:convert';

import 'package:flutter/services.dart';

/// One firmware motion recorded by `firmware/espidf/tools/motion_timeline`
/// from the real `MotionController` code, with the firmware default timing.
class MotionTimeline {
  MotionTimeline({
    required this.name,
    required this.durationMs,
    required this.servo,
    required this.faces,
  });

  final String name;
  final int durationMs;

  /// (time ms, joint, logical angle or -1 when disabled), in time order.
  final List<(int, String, int)> servo;

  /// (time ms, face name), in time order.
  final List<(int, String)> faces;
}

class MotionLibrary {
  MotionLibrary._(this.motions, this.timing);

  static const asset = 'assets/motions/motions.json';

  /// Motions in firmware command order.
  final Map<String, MotionTimeline> motions;

  /// Firmware timing the timelines were recorded with.
  final Map<String, dynamic> timing;

  static Future<MotionLibrary> load([AssetBundle? bundle]) async =>
      parse(await (bundle ?? rootBundle).loadString(asset));

  static MotionLibrary parse(String json) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    final joints = (data['joints'] as List).cast<String>();
    final motions = <String, MotionTimeline>{};
    for (final entry in (data['motions'] as Map<String, dynamic>).entries) {
      final motion = entry.value as Map<String, dynamic>;
      motions[entry.key] = MotionTimeline(
        name: entry.key,
        durationMs: motion['durationMs'] as int,
        servo: [
          for (final event in motion['servo'] as List)
            (event[0] as int, joints[event[1] as int], event[2] as int),
        ],
        faces: [
          for (final event in motion['face'] as List)
            (event[0] as int, event[1] as String),
        ],
      );
    }
    return MotionLibrary._(motions, data['timing'] as Map<String, dynamic>);
  }
}
