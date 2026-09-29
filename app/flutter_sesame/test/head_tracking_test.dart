import 'dart:math';

import 'package:flutter_sesame/vr/head_tracking.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Quat = ({double w, double x, double y, double z});

Quat axisAngle(double ax, double ay, double az, double degrees) {
  final half = degrees * pi / 360;
  return (
    w: cos(half),
    x: ax * sin(half),
    y: ay * sin(half),
    z: az * sin(half),
  );
}

Quat mul(Quat a, Quat b) => (
  w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
  x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
  y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
  z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
);

/// Phone upright in front of the eyes, looking [yaw] degrees left of world
/// north and [pitch] degrees up, rolled [roll] degrees about its screen
/// normal (90: landscape).
HeadPose pose(double yaw, double pitch, {double roll = 0}) {
  final q = mul(
    mul(axisAngle(0, 0, 1, yaw), axisAngle(1, 0, 0, 90 + pitch)),
    axisAngle(0, 0, 1, roll),
  );
  return HeadPose.fromQuaternion(q.w, q.x, q.y, q.z);
}

void main() {
  test('flat on a table the back camera looks straight down', () {
    final flat = HeadPose.fromQuaternion(1, 0, 0, 0);
    expect(flat.pitch, closeTo(-90, 1e-9));
  });

  test('yaw grows to the left and pitch upward', () {
    expect(pose(0, 0).yaw, closeTo(0, 1e-9));
    expect(pose(0, 0).pitch, closeTo(0, 1e-9));
    expect(pose(30, 0).yaw, closeTo(30, 1e-9));
    expect(pose(-45, 0).yaw, closeTo(-45, 1e-9));
    expect(pose(0, 20).pitch, closeTo(20, 1e-9));
    expect(pose(0, -35).pitch, closeTo(-35, 1e-9));
    final both = pose(25, 15);
    expect(both.yaw, closeTo(25, 1e-9));
    expect(both.pitch, closeTo(15, 1e-9));
  });

  test('portrait and landscape give the same view direction', () {
    for (final roll in [90.0, -90.0, 180.0]) {
      final rolled = pose(40, -10, roll: roll);
      expect(rolled.yaw, closeTo(40, 1e-9));
      expect(rolled.pitch, closeTo(-10, 1e-9));
    }
  });

  test('aim is relative to the recentered pose and clamped', () {
    final aim = HeadAim();
    expect(aim.aim(pose(0, 0)), isNull);
    aim.recenter(pose(170, 5));
    expect(aim.aim(pose(170, 5)), (pan: 90, tilt: 90));
    // Turning 30 degrees left across the ±180 heading seam.
    expect(aim.aim(pose(-160, 5)), (pan: 120, tilt: 90));
    expect(aim.aim(pose(150, 25)), (pan: 70, tilt: 110));
    expect(aim.aim(pose(170 + 100, -89)), (pan: 180, tilt: 0));
  });
}
