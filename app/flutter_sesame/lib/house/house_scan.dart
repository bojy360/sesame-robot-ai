import 'dart:math' as math;
import 'dart:typed_data';

import 'robot_house.dart';

const _step = 0.035;
int _key(int x, int y, int z) =>
    ((x + 128) << 16) | ((y + 128) << 8) | (z + 128);

class _Cell {
  _Cell(this.x, this.y, this.z);
  final int x, y, z;
  int count = 0, r = 0, g = 0, b = 0;
  void add(int red, int green, int blue, [int weight = 1]) {
    count += weight;
    r += red * weight;
    g += green * weight;
    b += blue * weight;
  }
}

/// A connected observed surface, never a model-invented piece of furniture.
class ScanRegion {
  ScanRegion(this.id, this.bounds, this.count, this.color, this.cells);
  final String id, color;

  /// World min x,y,z and max x,y,z in metres (z up).
  final List<double> bounds;
  final int count;

  /// Local x, up, front(-world y), side in metres; then RGB.
  final List<List<num>> cells;
  Map<String, Object> toJson() => {
    'id': id,
    'bounds': bounds,
    'points': count,
    'color': color,
  };
}

/// Extract geometry from the full final cloud. Only the small numeric sample
/// is bounded; object placement and dimensions never come from that sample.
class HouseScan {
  HouseScan.fromPoints(Uint8List bytes, {this.objects = const []}) {
    final data = ByteData.sublistView(bytes);
    pointCount = bytes.length ~/ 16;
    final stride = math.max(1, (pointCount / 512).ceil());
    final grid = <int, _Cell>{};
    var floorCount = 0, floorR = 0, floorG = 0, floorB = 0;
    for (var i = 0; i < pointCount; i++) {
      final offset = i * 16;
      final x = data.getFloat32(offset, Endian.little);
      final y = data.getFloat32(offset + 4, Endian.little);
      final z = data.getFloat32(offset + 8, Endian.little);
      if ([x, y, z].any((n) => !n.isFinite || n.abs() > 4)) continue;
      final r = data.getUint8(offset + 12),
          g = data.getUint8(offset + 13),
          b = data.getUint8(offset + 14);
      if (i % stride == 0) samples.add([x, y, z, r, g, b]);
      // The tabletop is the support, not a connected bridge between objects.
      if (z < _step) {
        floorCount++;
        floorR += r;
        floorG += g;
        floorB += b;
        continue;
      }
      final ix = (x / _step).floor(),
          iy = (y / _step).floor(),
          iz = (z / _step).floor();
      (grid.putIfAbsent(
        _key(ix, iy, iz),
        () => _Cell(ix, iy, iz),
      )).add(r, g, b);
    }
    if (floorCount > 0) {
      String channel(int v) =>
          (v ~/ floorCount).toRadixString(16).padLeft(2, '0');
      floorColor = '#${channel(floorR)}${channel(floorG)}${channel(floorB)}';
    }
    final remaining = Map<int, _Cell>.fromEntries(
      grid.entries.where((e) => e.value.count >= 2),
    );
    final components = <List<_Cell>>[];
    while (remaining.isNotEmpty) {
      final first = remaining.keys.first;
      final queue = <_Cell>[remaining.remove(first)!];
      for (var i = 0; i < queue.length; i++) {
        final c = queue[i];
        for (var dx = -1; dx <= 1; dx++) {
          for (var dy = -1; dy <= 1; dy++) {
            for (var dz = -1; dz <= 1; dz++) {
              final next = remaining.remove(_key(c.x + dx, c.y + dy, c.z + dz));
              if (next != null) queue.add(next);
            }
          }
        }
      }
      if (queue.length >= 2 &&
          queue.fold<int>(0, (n, c) => n + c.count) >= 20) {
        components.add(queue);
      }
    }
    components.sort(
      (a, b) => b
          .fold<int>(0, (n, c) => n + c.count)
          .compareTo(a.fold<int>(0, (n, c) => n + c.count)),
    );
    for (final component in components.take(24)) {
      final min = [double.infinity, double.infinity, double.infinity];
      final max = [
        double.negativeInfinity,
        double.negativeInfinity,
        double.negativeInfinity,
      ];
      var count = 0, r = 0, g = 0, b = 0;
      for (final c in component) {
        final xyz = [c.x, c.y, c.z];
        for (var axis = 0; axis < 3; axis++) {
          min[axis] = math.min(min[axis], xyz[axis] * _step);
          max[axis] = math.max(max[axis], (xyz[axis] + 1) * _step);
        }
        count += c.count;
        r += c.r;
        g += c.g;
        b += c.b;
      }
      var side = math.max(
        _step,
        List.generate(3, (i) => max[i] - min[i]).reduce(math.max) / 24,
      );
      Map<String, _Cell> coarsen() {
        final cells = <String, _Cell>{};
        for (final c in component) {
          final x = (((c.x + 0.5) * _step - min[0]) / side).floor();
          final y = (((c.y + 0.5) * _step - min[1]) / side).floor();
          final z = (((c.z + 0.5) * _step - min[2]) / side).floor();
          (cells.putIfAbsent(
            '$x,$y,$z',
            () => _Cell(x, y, z),
          )).add(c.r ~/ c.count, c.g ~/ c.count, c.b ~/ c.count, c.count);
        }
        return cells;
      }

      var coarse = coarsen();
      while (coarse.length > 1800) {
        side *= 1.25;
        coarse = coarsen();
      }
      String hex(int v) => (v ~/ count).toRadixString(16).padLeft(2, '0');
      regions.add(
        ScanRegion(
          'R${regions.length + 1}',
          [...min, ...max],
          count,
          '#${hex(r)}${hex(g)}${hex(b)}',
          [
            for (final c in coarse.values)
              [
                (c.x + 0.5) * side - (max[0] - min[0]) / 2,
                (c.z + 0.5) * side,
                -((c.y + 0.5) * side - (max[1] - min[1]) / 2),
                side,
                c.r ~/ c.count,
                c.g ~/ c.count,
                c.b ~/ c.count,
              ],
          ],
        ),
      );
    }
  }
  late final int pointCount;
  String floorColor = '#b2a394';
  final samples = <List<num>>[];
  final regions = <ScanRegion>[];
  final List<Map<String, Object?>> objects;
  bool get usable =>
      pointCount >= 200 && samples.length >= 30 && regions.isNotEmpty;
  Map<String, Object> toJson() => {
    'pointCount': pointCount,
    'coordinates':
        'World metres: x=right,y=forward,z=up; table z=0. Region boxes in rendered images use these exact IDs.',
    'regions': regions.map((r) => r.toJson()).toList(),
    'samples_xyz_rgb': samples,
    'detectedObjects': objects,
  };

  /// The model may annotate an observed region, but cannot place, resize,
  /// recolor, remove, or invent geometry. Unclear regions retain scan voxels.
  RobotHouse reconstruct(Map<String, dynamic> response, List<ScanView> views) {
    if (response['objects'] is! List) throw const FormatException('缺少点云区域识别结果');
    final annotations = <String, Map>{};
    for (final raw in response['objects'] as List) {
      if (raw is! Map || !regions.any((r) => r.id == raw['sourceId'])) {
        throw const FormatException('模型引用了不存在的点云区域');
      }
      if (annotations.containsKey(raw['sourceId'])) {
        throw const FormatException('点云区域被重复识别');
      }
      if (!houseObjectTypes.contains(raw['type']) ||
          raw['evidence'] is! String ||
          (raw['evidence'] as String).trim().isEmpty) {
        throw const FormatException('缺少可核对的重建依据');
      }
      final confidence = raw['confidence'];
      if (confidence is! num ||
          !confidence.isFinite ||
          confidence < 0 ||
          confidence > 1) {
        throw const FormatException('缺少识别置信度');
      }
      annotations[raw['sourceId'] as String] = confidence >= 0.8
          ? raw
          : {...raw, 'type': 'scan', 'name': '扫描轮廓 ${raw['sourceId']}'};
    }
    return RobotHouse.fromJson({
      'version': 2,
      'name': response['name'],
      'floor': floorColor,
      'wall': '#a8bfb6',
      'pointCount': pointCount,
      'views': views.map((v) => v.toJson()).toList(),
      'createdAt': DateTime.now().toIso8601String(),
      'collected': <int>[],
      'objects': [
        for (final region in regions)
          {
            'sourceId': region.id,
            'type': annotations[region.id]?['type'] ?? 'scan',
            'name': annotations[region.id]?['name'] ?? '点云区域 ${region.id}',
            'evidence': annotations[region.id]?['evidence'] ?? '未能可靠辨认，保留扫描轮廓',
            'x': (region.bounds[0] + region.bounds[3]) / 2,
            'y': region.bounds[2],
            'z': -(region.bounds[1] + region.bounds[4]) / 2,
            'size': [
              region.bounds[3] - region.bounds[0],
              region.bounds[5] - region.bounds[2],
              region.bounds[4] - region.bounds[1],
            ],
            'color': region.color,
            'rotation': 0,
            'scale': 1,
            'cells': region.cells,
          },
      ],
    });
  }
}

class HousePhoto {
  const HousePhoto(this.bytes, {this.pose, this.pan, this.tilt});
  final Uint8List bytes;
  final List<double>? pose;
  final int? pan, tilt;
  Map<String, Object?> toJson() => {
    'worldFromCamera': pose,
    'pan': pan,
    'tilt': tilt,
  };
}

/// Actual rendered images of the final cloud, not photos or a model mockup.
class ScanView {
  const ScanView(this.label, this.jpegBase64);
  final String label, jpegBase64;
  Map<String, String> toJson() => {'label': label, 'jpeg': jpegBase64};
}
