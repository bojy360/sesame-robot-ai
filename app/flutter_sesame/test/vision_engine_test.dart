import 'package:flutter/services.dart';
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
    expect(result.replacePoints, isFalse);
    expect(result.stats.depthStatus, 'ok');
  });

  test('stationary panorama can replace the map with an empty snapshot', () {
    final map = reply()
      ..['replacePoints'] = true
      ..['points'] = Uint8List(0);
    final result = VisionResult.fromMap(map);
    expect(result.replacePoints, isTrue);
    expect(result.points, isEmpty);
    expect(result.surface, isNull);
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

  test('the robot marker and body pose are parsed from overhead frames', () {
    final body = List<double>.generate(16, (i) => i % 5 == 0 ? 1 : 0);
    final map = reply()
      ..['body'] = body
      ..['markers'] = [
        {
          'id': RobotRig.markerId,
          'mapped': false,
          'robot': true,
          'corners': [0.1, 0.2, 0.3, 0.2, 0.3, 0.4, 0.1, 0.4],
        },
      ];
    final result = VisionResult.fromMap(map);
    expect(result.body, body);
    expect(result.markers.single.robot, isTrue);
    expect(VisionResult.fromMap(reply()).markers.single.robot, isFalse);
  });

  test('robot rig settings round-trip and reject bad values', () {
    const rig = RobotRig(markerSize: 0.035, forward: 0.05, height: -0.01);
    final restored = RobotRig.fromMap(rig.toMap())!;
    expect(restored.markerSize, 0.035);
    expect(restored.forward, 0.05);
    expect(restored.height, -0.01);
    expect(rig.toMap()['markerId'], RobotRig.markerId);
    expect(RobotRig.fromMap({'markerSize': 0.04}), isNull);
  });

  group('channel', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('sesame/vision');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return call.method == 'process' ? reply() : null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('frames carry their role and the gimbal angles', () async {
      final engine = VisionEngine();
      await engine.process(
        JpegFrame(Uint8List(4)),
        role: VisionRole.robot,
        gimbal: (pan: 120, tilt: -1),
      );
      await engine.process(JpegFrame(Uint8List(4)));
      final robot = calls[0].arguments as Map<Object?, Object?>;
      expect(robot['role'], 'robot');
      expect(robot['gimbal'], [120, -1]);
      final camera = calls[1].arguments as Map<Object?, Object?>;
      expect(camera['role'], 'camera');
      expect(camera.containsKey('gimbal'), isFalse);
    });

    test('setting and clearing the rig', () async {
      final engine = VisionEngine();
      await engine.setRig(const RobotRig());
      await engine.setRig(null);
      expect(calls.map((c) => c.method), ['rig', 'rig']);
      expect(
        (calls[0].arguments as Map<Object?, Object?>)['markerId'],
        RobotRig.markerId,
      );
      expect(calls[1].arguments, isEmpty);
    });

    test('a standing robot sends only its camera height', () async {
      await VisionEngine().setFixedRobot(height: 0.13);
      expect(calls.single.method, 'rig');
      expect(calls.single.arguments, {'fixed': true, 'height': 0.13});
    });
  });

  test('object labels are shown in Chinese, unknown ones as-is', () {
    expect(objectLabelZh('cup'), '杯子');
    expect(objectLabelZh('robot'), 'robot');
  });
}
