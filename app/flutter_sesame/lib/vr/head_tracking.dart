import 'dart:math';

import 'package:flutter/services.dart';

/// Where the phone's back camera points, i.e. where the wearer looks when
/// the phone sits in a VR headset, in degrees.
class HeadPose {
  const HeadPose({required this.yaw, required this.pitch});

  /// Heading, positive to the left. Its zero is arbitrary (the sensor has
  /// no compass), so only differences matter.
  final double yaw;

  /// Positive above the horizon.
  final double pitch;

  /// Pose from a device-to-world quaternion (world Z up), as streamed by
  /// Android's rotation vector. The view direction is the device's -Z axis
  /// (out of the back), so the result does not depend on whether the phone
  /// is held in portrait or landscape.
  factory HeadPose.fromQuaternion(double w, double x, double y, double z) {
    // Third column of the rotation matrix: device Z in world coordinates.
    final zx = 2 * (x * z + w * y);
    final zy = 2 * (y * z - w * x);
    final zz = 1 - 2 * (x * x + y * y);
    // Looking along -Z; world X is to the right of world Y seen from above,
    // so atan2(x, y) grows turning right.
    final heading = atan2(-zx, -zy);
    return HeadPose(
      yaw: -heading * 180 / pi,
      pitch: asin((-zz).clamp(-1.0, 1.0)) * 180 / pi,
    );
  }

  @override
  String toString() =>
      'HeadPose(yaw: ${yaw.toStringAsFixed(1)}, '
      'pitch: ${pitch.toStringAsFixed(1)})';
}

/// Maps head poses to gimbal angles: the pose captured by [recenter] is the
/// gimbal's 90/90 center, and turning the head left/up by some angle turns
/// the gimbal the same angle left/up.
class HeadAim {
  HeadPose? _center;

  bool get centered => _center != null;

  void recenter(HeadPose pose) => _center = pose;

  /// Gimbal (pan, tilt) in 0..180 for [pose]; the robot clamps them further
  /// to its own limits. Null until [recenter] has been called.
  ({int pan, int tilt})? aim(HeadPose pose) {
    final center = _center;
    if (center == null) return null;
    // Shortest way round, so crossing ±180° heading does not flip the pan.
    final yaw = (pose.yaw - center.yaw + 540) % 360 - 180;
    final pitch = pose.pitch - center.pitch;
    return (
      pan: (90 + yaw).round().clamp(0, 180),
      tilt: (90 + pitch).round().clamp(0, 180),
    );
  }
}

/// Head poses from the phone's orientation sensor (Android only). Listening
/// also keeps the screen on.
Stream<HeadPose> headPoses() => const EventChannel('sesame/head/events')
    .receiveBroadcastStream()
    .map((event) {
      final q = (event as List).cast<double>();
      return HeadPose.fromQuaternion(q[0], q[1], q[2], q[3]);
    });
