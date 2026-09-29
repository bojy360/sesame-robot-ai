import 'dart:typed_data';

import 'package:flutter_sesame/vision/object_labels.dart';
import 'package:flutter_sesame/vision/vision_engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// A `process` reply as the platform channel delivers it (untyped maps).
Map<Object?, Object?> reply({List<double>? pose, Object? map}) => {
  'width': 720,
  'height': 1280,
  'intrinsics': [1000.0, 1000.0, 359.5, 639.5],
  'pose': pose,
  'markers': [
    {
      'id': 3,
      'mapped': true,
      'corners': [0.1, 0.2, 0.3, 0.2, 0.3, 0.4, 0.1, 0.4],
    },
  ],
  'map': ?map,
  'boxes': [
    {
      'label': 'cup',
      'score': 0.8,
      'box': [0.5, 0.5, 0.6, 0.7],
    },
  ],
  'objects': [
    {
      'id': 1,
      'label': 'cup',
      'position': [0.1, 0.2, 0.0],
      'size': [0.07, 0.07, 0.09],
    },
  ],
  'points': Uint8List(32),
  'stats': {
    'trackMs': 12,
    'depthMs': 180,
    'depthStatus': 'ok',
    'points': 2,
    'mapped': 1,
  },
};

void main() {
  test('parses a tracked frame', () {
    final pose = List<double>.generate(16, (i) => i % 5 == 0 ? 1 : 0);
    final result = VisionResult.fromMap(
      reply(
        pose: pose,
        map: [
          {'id': 3, 'pose': pose},
        ],
      ),
    );
    expect(result.tracking, isTrue);
    expect(result.imageSize.width, 720);
    expect(result.pose, pose);
    expect(result.markers.single.id, 3);
    expect(result.markers.single.corners, hasLength(4));
    expect(result.markers.single.corners[2].dx, closeTo(0.3, 1e-9));
    expect(result.map!.single.id, 3);
    expect(result.boxes.single.box.bottom, closeTo(0.7, 1e-9));
    expect(result.objects.single.size[2], closeTo(0.09, 1e-9));
    expect(result.points.length ~/ 16, 2);
    expect(result.stats.depthStatus, 'ok');
  });

  test('a lost frame has no pose and an unchanged map is omitted', () {
    final result = VisionResult.fromMap(reply());
    expect(result.tracking, isFalse);
    expect(result.map, isNull);
  });

  test('JPEG frames only send the camera model they have', () {
    final bytes = Uint8List(4);
    expect(JpegFrame(bytes, hfov: 60).arguments, {
      'format': 'jpeg',
      'bytes': bytes,
      'rotation': 0,
      'hfov': 60,
    });
  });

  test('object labels are shown in Chinese, unknown ones as-is', () {
    expect(objectLabelZh('cup'), '杯子');
    expect(objectLabelZh('robot'), 'robot');
  });
}
