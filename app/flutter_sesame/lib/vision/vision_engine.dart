import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

/// A camera frame for [VisionEngine]. [rotation] is the clockwise rotation in
/// degrees that makes the frame upright; all results are in the upright frame.
sealed class VisionFrame {
  const VisionFrame(this.rotation);

  final int rotation;

  Map<String, Object?> get arguments;
}

/// NV21 frame from the `camera` plugin on Android. [cameraId] (the Camera2
/// id, `CameraDescription.name`) lets the native side read the lens
/// intrinsics.
class Nv21Frame extends VisionFrame {
  Nv21Frame(this.image, {required this.cameraId, required int rotation})
    : super(rotation);

  final CameraImage image;
  final String cameraId;

  @override
  Map<String, Object?> get arguments => {
    'format': 'nv21',
    'bytes': image.planes.first.bytes,
    'width': image.width,
    'height': image.height,
    'bytesPerRow': image.planes.first.bytesPerRow,
    'rotation': rotation,
    'cameraId': cameraId,
  };
}

/// JPEG frame, e.g. from the robot's camera stream. Pass calibrated
/// [intrinsics] (`[fx, fy, cx, cy]` in pixels, before rotation) when known;
/// otherwise the horizontal field of view [hfov] in degrees is used.
class JpegFrame extends VisionFrame {
  const JpegFrame(this.bytes, {int rotation = 0, this.intrinsics, this.hfov})
    : super(rotation);

  final Uint8List bytes;
  final List<double>? intrinsics;
  final double? hfov;

  @override
  Map<String, Object?> get arguments => {
    'format': 'jpeg',
    'bytes': bytes,
    'rotation': rotation,
    'intrinsics': ?intrinsics,
    'hfov': ?hfov,
  };
}

/// What a frame is for. A [camera] frame finds its own pose from the
/// markers in view. With a [RobotRig] set, [tracker] frames come from an
/// overhead phone and only locate the robot by the marker on its back, and
/// [robot] frames come from the robot's camera and take their pose from that
/// and the gimbal angles.
enum VisionRole { camera, tracker, robot }

/// The robot's back marker and where its camera sits relative to it, all in
/// metres: [forward] ahead of the marker's centre and [height] above it
/// (negative when below), with the gimbal centred. The marker's top edge
/// points to the robot's front.
class RobotRig {
  const RobotRig({
    this.markerSize = defaultMarkerSize,
    this.forward = 0.03,
    this.height = 0.0,
  });

  /// `DICT_4X4_50` id of the printed robot marker
  /// (`docs/vision/aruco-robot-marker-a4.png`).
  static const markerId = 10;
  static const defaultMarkerSize = 0.04;

  final double markerSize;
  final double forward;
  final double height;

  Map<String, Object?> toMap() => {
    'markerId': markerId,
    'markerSize': markerSize,
    'forward': forward,
    'height': height,
  };

  static RobotRig? fromMap(Map<String, Object?> map) {
    final size = map['markerSize'];
    final forward = map['forward'];
    final height = map['height'];
    if (size is! num || forward is! num || height is! num) return null;
    return RobotRig(
      markerSize: size.toDouble(),
      forward: forward.toDouble(),
      height: height.toDouble(),
    );
  }
}

/// An ArUco marker in the frame; [corners] are 0..1 of the frame size.
class MarkerSighting {
  MarkerSighting.fromMap(Map<Object?, Object?> map)
    : id = map['id']! as int,
      mapped = map['mapped']! as bool,
      robot = map['robot'] == true,
      corners = _offsets(map['corners']! as List<Object?>);

  final int id;

  /// Whether the marker is part of the world map (usable for the pose).
  final bool mapped;

  /// Whether this is the marker on the robot's back ([RobotRig]).
  final bool robot;
  final List<Offset> corners;

  static List<Offset> _offsets(List<Object?> values) => [
    for (var i = 0; i + 1 < values.length; i += 2)
      Offset(
        (values[i]! as num).toDouble(),
        (values[i + 1]! as num).toDouble(),
      ),
  ];
}

/// A detected object in the frame; [box] is 0..1 of the frame size.
class DetectedBox {
  DetectedBox.fromMap(Map<Object?, Object?> map)
    : label = map['label']! as String,
      score = (map['score']! as num).toDouble(),
      box = _rect(map['box']! as List<Object?>);

  /// COCO label, e.g. `cup`.
  final String label;
  final double score;
  final Rect box;

  static Rect _rect(List<Object?> v) => Rect.fromLTRB(
    (v[0]! as num).toDouble(),
    (v[1]! as num).toDouble(),
    (v[2]! as num).toDouble(),
    (v[3]! as num).toDouble(),
  );
}

/// An object placed on the table in world coordinates (metres, z up).
class WorldObject {
  WorldObject.fromMap(Map<Object?, Object?> map)
    : id = map['id']! as int,
      label = map['label']! as String,
      position = _doubles(map['position']),
      size = _doubles(map['size']);

  final int id;
  final String label;

  /// Footprint centre on the table.
  final List<double> position;

  /// Width, depth, height.
  final List<double> size;
}

/// One marker of the world map with its world-from-marker pose.
class MapMarker {
  MapMarker.fromMap(Map<Object?, Object?> map)
    : id = map['id']! as int,
      pose = _doubles(map['pose']);

  final int id;
  final List<double> pose;
}

/// The latest key frame as a textured depth surface.
class DepthSurface {
  DepthSurface.fromMap(Map<Object?, Object?> map)
    : pose = _doubles(map['pose']),
      intrinsics = _doubles(map['intrinsics']),
      width = map['width']! as int,
      height = map['height']! as int,
      step = map['step']! as int,
      columns = map['columns']! as int,
      rows = map['rows']! as int,
      depth = map['depth']! as Uint8List,
      image = map['image']! as Uint8List;

  /// World-from-camera, like [VisionResult.pose].
  final List<double> pose;

  /// `[fx, fy, cx, cy]` of the [width] x [height] depth image.
  final List<double> intrinsics;
  final int width;
  final int height;

  /// Grid spacing in depth-image pixels.
  final int step;
  final int columns;
  final int rows;

  /// [columns] x [rows] float32 depths in metres (little-endian); 0 = none.
  final Uint8List depth;

  /// The frame as JPEG, covering the same view as the depth image.
  final Uint8List image;
}

/// Pipeline timings and counters.
class VisionStats {
  VisionStats.fromMap(Map<Object?, Object?> map)
    : trackMs = map['trackMs']! as int,
      depthMs = map['depthMs']! as int,
      depthStatus = map['depthStatus']! as String,
      points = map['points']! as int,
      mapped = map['mapped']! as int;

  final int trackMs;
  final int depthMs;

  /// `ok`, `no_table` (not enough table in view to scale depth), `full`,
  /// `none` (no depth frame yet) or `off` (no depth model).
  final String depthStatus;
  final int points;

  /// Markers in the world map.
  final int mapped;
}

/// Result of one frame.
class VisionResult {
  VisionResult.fromMap(Map<Object?, Object?> map)
    : imageSize = Size(
        (map['width']! as int).toDouble(),
        (map['height']! as int).toDouble(),
      ),
      intrinsics = _doubles(map['intrinsics']),
      pose = map['pose'] == null ? null : _doubles(map['pose']),
      body = map['body'] == null ? null : _doubles(map['body']),
      markers = [
        for (final m in map['markers']! as List<Object?>)
          MarkerSighting.fromMap(m! as Map<Object?, Object?>),
      ],
      map = map['map'] == null
          ? null
          : [
              for (final m in map['map']! as List<Object?>)
                MapMarker.fromMap(m! as Map<Object?, Object?>),
            ],
      boxes = [
        for (final b in map['boxes']! as List<Object?>)
          DetectedBox.fromMap(b! as Map<Object?, Object?>),
      ],
      objects = [
        for (final o in map['objects']! as List<Object?>)
          WorldObject.fromMap(o! as Map<Object?, Object?>),
      ],
      points = map['points']! as Uint8List,
      replacePoints = map['replacePoints'] == true,
      surface = map['surface'] == null
          ? null
          : DepthSurface.fromMap(map['surface']! as Map<Object?, Object?>),
      stats = VisionStats.fromMap(map['stats']! as Map<Object?, Object?>);

  /// Upright frame size in pixels.
  final Size imageSize;

  /// Upright `[fx, fy, cx, cy]` in pixels.
  final List<double> intrinsics;

  /// World-from-camera transform, row-major 4x4, OpenCV camera axes (+X
  /// right, +Y down, +Z forward in the upright frame); `null` when lost.
  final List<double>? pose;

  /// World-from-body of the robot (+Y its front), while an overhead camera
  /// sees its back marker ([RobotRig]).
  final List<double>? body;
  final List<MarkerSighting> markers;

  /// The whole marker map, only when it changed since the previous frame.
  final List<MapMarker>? map;
  final List<DetectedBox> boxes;
  final List<WorldObject> objects;

  /// New point-cloud points: 16 bytes each, float32 x, y, z (little-endian)
  /// then r, g, b, 255.
  final Uint8List points;

  /// A complete stationary panorama snapshot, including removal of old depths.
  final bool replacePoints;

  /// A new key-frame surface, when one finished since the previous frame.
  final DepthSurface? surface;
  final VisionStats stats;

  bool get tracking => pose != null;
}

/// Which optional parts of the pipeline loaded.
class VisionFeatures {
  const VisionFeatures({
    required this.depth,
    required this.objects,
    required this.errors,
  });

  final bool depth;
  final bool objects;
  final List<String> errors;
}

/// Robot-vision pipeline running natively (Android `VisionChannel.kt`):
/// ArUco camera pose, Depth Anything V2 point cloud and object detection.
class VisionEngine {
  static const _channel = MethodChannel('sesame/vision');
  static const depthModelAsset =
      'assets/models/depth_anything_v2_small_uint8.onnx';
  static const detectorModelAsset = 'assets/models/efficientdet_lite0.tflite';

  /// Printed marker side (black square) in metres.
  static const defaultMarkerSize = 0.05;

  /// Only the Android pipeline exists for now.
  static bool get supported => Platform.isAndroid;

  Future<VisionFeatures> open({double markerSize = defaultMarkerSize}) async {
    final depth = await rootBundle.load(depthModelAsset);
    final detector = await rootBundle.load(detectorModelAsset);
    final result = await _channel.invokeMapMethod<String, Object?>('init', {
      'depthModel': depth.buffer.asUint8List(
        depth.offsetInBytes,
        depth.lengthInBytes,
      ),
      'detectorModel': detector.buffer.asUint8List(
        detector.offsetInBytes,
        detector.lengthInBytes,
      ),
      'markerSize': markerSize,
    });
    return VisionFeatures(
      depth: result?['depth'] == true,
      objects: result?['objects'] == true,
      errors: [...?(result?['errors'] as List<Object?>?)?.cast<String>()],
    );
  }

  /// Processes [frame] in [role]; [gimbal] are the robot's current gimbal
  /// angles (degrees, 90 = centred, -1 = off), used with a [RobotRig].
  Future<VisionResult> process(
    VisionFrame frame, {
    VisionRole role = VisionRole.camera,
    ({int pan, int tilt})? gimbal,
  }) async {
    final result = await _channel.invokeMethod<Map<Object?, Object?>>(
      'process',
      {
        ...frame.arguments,
        'role': role.name,
        if (gimbal != null) 'gimbal': [gimbal.pan, gimbal.tilt],
      },
    );
    return VisionResult.fromMap(result!);
  }

  /// Tracks the robot by its back marker ([VisionRole.tracker] and
  /// [VisionRole.robot] frames), or stops with null. The robot marker never
  /// joins the world map meanwhile.
  Future<void> setRig(RobotRig? rig) =>
      _channel.invokeMethod<void>('rig', rig?.toMap() ?? const {});

  /// The robot stands still at the world origin on the table and only its
  /// gimbal turns: [VisionRole.robot] frames take their pose from the gimbal
  /// angles and the camera's [height] above the table (metres, gimbal
  /// centred). Cleared by [setRig].
  Future<void> setFixedRobot({required double height}) =>
      _channel.invokeMethod<void>('rig', {'fixed': true, 'height': height});

  /// Clears the world map, point cloud and objects; optionally changes the
  /// marker size.
  Future<void> reset({double? markerSize}) =>
      _channel.invokeMethod<void>('reset', {'markerSize': ?markerSize});

  Future<void> close() => _channel.invokeMethod<void>('close');
}

List<double> _doubles(Object? values) => [
  for (final v in values! as List<Object?>) (v! as num).toDouble(),
];
