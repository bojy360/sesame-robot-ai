import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/app_database.dart';

const houseObjectTypes = {
  'desk',
  'chair',
  'shelf',
  'plant',
  'screen',
  'toy',
  'lamp',
  'cushion',
  'box',
  'mug',
  'scan',
};

String _label(Object? value, String fallback) {
  if (value is! String || value.trim().isEmpty) return fallback;
  return String.fromCharCodes(
    value.replaceAll(RegExp(r'[\x00-\x1f]'), '').trim().runes.take(12),
  );
}

String _color(Object? value, String fallback) =>
    value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)
    ? value
    : fallback;

double _number(Object? value, double min, double max) {
  if (value is! num || !value.isFinite) throw const FormatException('小屋布局无效');
  return value.toDouble().clamp(min, max);
}

/// Data only: model output never becomes HTML, JavaScript or a resource URL.
@immutable
class HouseObject {
  const HouseObject({
    required this.type,
    required this.name,
    required this.x,
    required this.z,
    required this.scale,
    required this.rotation,
    required this.color,
    this.y = 0,
    this.size,
    this.sourceId = '',
    this.evidence = '',
    this.cells = const [],
  });

  factory HouseObject.fromJson(
    Map<String, dynamic> json, {
    bool anchored = false,
  }) {
    final type = json['type'];
    if (!houseObjectTypes.contains(type)) throw const FormatException('家具类型无效');
    return HouseObject(
      type: type as String,
      name: _label(json['name'], '小摆件'),
      x: _number(json['x'], anchored ? -4 : -0.72, anchored ? 4 : 0.72),
      z: _number(json['z'], anchored ? -4 : -0.72, anchored ? 4 : 0.72),
      scale: _number(json['scale'], 0.6, 1.3),
      rotation: _number(json['rotation'], -180, 180),
      color: _color(json['color'], '#c7986b'),
      y: anchored ? _number(json['y'], -4, 4) : 0,
      sourceId: anchored && json['sourceId'] is String
          ? json['sourceId'] as String
          : '',
      evidence: anchored && json['evidence'] is String
          ? String.fromCharCodes((json['evidence'] as String).runes.take(160))
          : '',
      size: anchored ? _size(json['size']) : null,
      cells: anchored ? _cells(json['cells']) : const [],
    );
  }
  final String type, name, color;
  final double x, z, scale, rotation, y;
  final List<double>? size;
  final String sourceId, evidence;
  final List<List<num>> cells;
  static List<double> _size(Object? raw) {
    if (raw is! List || raw.length != 3) throw const FormatException('点云尺寸无效');
    return List.unmodifiable(raw.map((n) => _number(n, 0.005, 8)));
  }

  static List<List<num>> _cells(Object? raw) {
    if (raw is! List || raw.length > 2048) {
      throw const FormatException('点云轮廓无效');
    }
    return List.unmodifiable(
      raw.map((row) {
        if (row is! List ||
            row.length != 7 ||
            row.any((n) => n is! num || !n.isFinite)) {
          throw const FormatException('点云轮廓无效');
        }
        return List<num>.unmodifiable([
          for (var i = 0; i < 4; i++) _number(row[i], i == 3 ? 0.001 : -8, 8),
          for (var i = 4; i < 7; i++) _number(row[i], 0, 255).toInt(),
        ]);
      }),
    );
  }

  Map<String, Object> toJson() => {
    'type': type,
    'name': name,
    'x': x,
    'z': z,
    'scale': scale,
    'rotation': rotation,
    'color': color,
    if (size != null) ...{
      'y': y,
      'size': size!,
      'sourceId': sourceId,
      'evidence': evidence,
      'cells': cells,
    },
  };
}

@immutable
class RobotHouse {
  const RobotHouse({
    required this.name,
    required this.floor,
    required this.wall,
    required this.objects,
    required this.createdAt,
    this.collected = const {},
    this.version = 1,
    this.pointCount = 0,
    this.views = const [],
  });

  factory RobotHouse.fromJson(Object? input) {
    if (input is! Map<String, dynamic> || !{1, 2}.contains(input['version'])) {
      throw const FormatException('小屋格式无效');
    }
    final raw = input['objects'];
    if (raw is! List ||
        raw.isEmpty ||
        raw.length > (input['version'] == 2 ? 24 : 12)) {
      throw const FormatException('家具数量无效');
    }
    return RobotHouse(
      version: input['version'] as int,
      pointCount: input['pointCount'] is int ? input['pointCount'] as int : 0,
      views: _views(input['views']),
      name: _label(input['name'], '小蛛之家'),
      floor: _color(input['floor'], '#d7b58d'),
      wall: _color(input['wall'], '#a8bfb6'),
      objects: List.unmodifiable(
        raw.map((e) {
          if (e is! Map<String, dynamic>) throw const FormatException('家具格式无效');
          return HouseObject.fromJson(e, anchored: input['version'] == 2);
        }),
      ),
      createdAt:
          DateTime.tryParse(input['createdAt'] as String? ?? '') ??
          DateTime.now(),
      collected: Set.unmodifiable(
        (input['collected'] is List ? input['collected'] as List : const [])
            .whereType<int>()
            .where((i) => i >= 0 && i < 3),
      ),
    );
  }
  final String name, floor, wall;
  final List<HouseObject> objects;
  final DateTime createdAt;
  final Set<int> collected;
  final int version, pointCount;
  final List<Map<String, String>> views;
  static List<Map<String, String>> _views(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List || raw.length > 4) throw const FormatException('点云视图无效');
    return List.unmodifiable(
      raw.map((view) {
        if (view is! Map ||
            view['label'] is! String ||
            view['jpeg'] is! String ||
            (view['jpeg'] as String).length > 2000000) {
          throw const FormatException('点云视图无效');
        }
        return Map<String, String>.unmodifiable({
          'label': view['label'] as String,
          'jpeg': view['jpeg'] as String,
        });
      }),
    );
  }

  Map<String, Object> toJson() => {
    'version': version,
    if (version == 2) ...{'pointCount': pointCount, 'views': views},
    'name': name,
    'floor': floor,
    'wall': wall,
    'objects': [for (final o in objects) o.toJson()],
    'createdAt': createdAt.toIso8601String(),
    'collected': collected.toList()..sort(),
  };

  RobotHouse collect(int star) => RobotHouse(
    version: version,
    pointCount: pointCount,
    views: views,
    name: name,
    floor: floor,
    wall: wall,
    objects: objects,
    createdAt: createdAt,
    collected: {...collected, star},
  );
}

class HouseStore extends ValueNotifier<RobotHouse?> {
  HouseStore({AppDatabase? db}) : _db = db ?? AppDatabase.shared, super(null);
  static final shared = HouseStore();
  static const key = 'robot_house_v1';
  final AppDatabase _db;
  Future<void>? _loading;
  Future<void> _writes = Future.value();

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    try {
      final raw = await _db.setting(key);
      if (raw == null || raw.isEmpty) return;
      value = RobotHouse.fromJson(jsonDecode(raw));
    } catch (error) {
      debugPrint('Robot house: $error');
    }
  }

  // Serialize writes so a late star collection cannot overwrite a new house.
  Future<void> save(RobotHouse house) {
    final next = _writes.then((_) async {
      await load();
      await _db.setSetting(key, jsonEncode(house.toJson()));
      value = house;
    });
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<bool> collect(int star) {
    final next = _writes.then((_) async {
      await load();
      final house = value;
      if (house == null ||
          star < 0 ||
          star >= 3 ||
          house.collected.contains(star)) {
        return false;
      }
      final updated = house.collect(star);
      await _db.setSetting(key, jsonEncode(updated.toJson()));
      value = updated;
      return true;
    });
    _writes = next.then<void>((_) {}).catchError((Object _) {});
    return next;
  }
}
