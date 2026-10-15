import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../data/app_database.dart';
import 'decal.dart';

/// A paintable part of the robot model. [name] is the viewer's part id
/// (`web_viewer/src/viewer.js`).
enum PaintPart {
  top('顶盖'),
  bottom('底盖'),
  frame('骨架'),
  thigh('大腿'),
  shin('小腿'),
  servo('舵机');

  const PaintPart(this.label);

  final String label;

  static PaintPart? byName(String name) {
    for (final part in values) {
      if (part.name == name) return part;
    }
    return null;
  }
}

enum PaintFinish {
  matte('哑光'),
  gloss('亮面'),
  metal('金属'),
  glow('荧光');

  const PaintFinish(this.label);

  final String label;
}

@immutable
class PartPaint {
  const PartPaint(this.color, [this.finish = PaintFinish.matte]);

  final Color color;
  final PaintFinish finish;

  PartPaint copyWith({Color? color, PaintFinish? finish}) =>
      PartPaint(color ?? this.color, finish ?? this.finish);

  Map<String, Object> toJson() => {
    'color': colorToHex(color),
    'finish': finish.name,
  };

  static PartPaint? fromJson(Object? json) {
    if (json is! Map) return null;
    final color = colorFromHex(json['color']);
    if (color == null) return null;
    final finish = PaintFinish.values.firstWhere(
      (f) => f.name == json['finish'],
      orElse: () => PaintFinish.matte,
    );
    return PartPaint(color, finish);
  }

  @override
  bool operator ==(Object other) =>
      other is PartPaint &&
      other.color.toARGB32() == color.toARGB32() &&
      other.finish == finish;

  @override
  int get hashCode => Object.hash(color.toARGB32(), finish);
}

/// `#rrggbb`, the sRGB form the viewer's `Color.set` takes.
String colorToHex(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

Color? colorFromHex(Object? hex) {
  if (hex is! String) return null;
  final match = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(hex);
  if (match == null) return null;
  return Color(0xff000000 | int.parse(match.group(1)!, radix: 16));
}

/// The robot's paint job: a [PartPaint] for every [PaintPart], plus
/// stickers ([decals]) on top.
@immutable
class PaintScheme {
  const PaintScheme(this.parts, [this.decals = const []]);

  static const maxDecals = 16;

  /// The model's own colors (its glTF materials, in sRGB).
  static const original = PaintScheme({
    PaintPart.top: PartPaint(Color(0xffd3d8dd)),
    PaintPart.bottom: PartPaint(Color(0xffd3d8dd)),
    PaintPart.frame: PartPaint(Color(0xff6c7681)),
    PaintPart.thigh: PartPaint(Color(0xffd3d8dd)),
    PaintPart.shin: PartPaint(Color(0xffd3d8dd)),
    PaintPart.servo: PartPaint(Color(0xff3c424b)),
  });

  final Map<PaintPart, PartPaint> parts;
  final List<Decal> decals;

  PartPaint operator [](PaintPart part) => parts[part] ?? original.parts[part]!;

  PaintScheme withPart(PaintPart part, PartPaint paint) =>
      PaintScheme({...parts, part: paint}, decals);

  PaintScheme withDecals(List<Decal> decals) =>
      PaintScheme(parts, List.unmodifiable(decals.take(maxDecals)));

  /// This scheme's colors with [other]'s decals, for applying a preset.
  PaintScheme withColorsOf(PaintScheme other) =>
      PaintScheme(other.parts, decals);

  bool sameColors(PaintScheme other) =>
      PaintPart.values.every((part) => other[part] == this[part]);

  Map<String, Object> toJson() => {
    'v': 1,
    'parts': {
      for (final part in PaintPart.values) part.name: this[part].toJson(),
    },
    'decals': [for (final decal in decals) decal.toJson()],
  };

  /// What `window.sesame.setPaint` takes.
  Map<String, Object> toViewerJson() => {
    'parts': {
      for (final part in PaintPart.values) part.name: this[part].toJson(),
    },
    'decals': [for (final decal in decals) decal.toViewerJson()],
  };

  /// Unknown or broken entries fall back to [original].
  static PaintScheme fromJson(Object? json) {
    final raw = json is Map ? json['parts'] : null;
    if (raw is! Map) return original;
    final decals = (json as Map)['decals'];
    return PaintScheme(
      {
        for (final part in PaintPart.values)
          part: PartPaint.fromJson(raw[part.name]) ?? original[part],
      },
      List.unmodifiable([
        if (decals is List)
          for (final d in decals.take(maxDecals)) ?Decal.fromJson(d),
      ]),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PaintScheme &&
      sameColors(other) &&
      listEquals(other.decals, decals);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(PaintPart.values.map((p) => this[p])),
    Object.hashAll(decals),
  );
}

PaintScheme _scheme({
  required int shell,
  required int frame,
  int? bottom,
  int? thigh,
  int? shin,
  required int servo,
  PaintFinish finish = PaintFinish.matte,
  PaintFinish? legFinish,
  PaintFinish servoFinish = PaintFinish.matte,
}) => PaintScheme({
  PaintPart.top: PartPaint(Color(shell), finish),
  PaintPart.bottom: PartPaint(Color(bottom ?? shell), finish),
  PaintPart.frame: PartPaint(Color(frame), finish),
  PaintPart.thigh: PartPaint(Color(thigh ?? shell), legFinish ?? finish),
  PaintPart.shin: PartPaint(Color(shin ?? shell), legFinish ?? finish),
  PaintPart.servo: PartPaint(Color(servo), servoFinish),
});

/// Ready-made schemes, the factory look first.
final paintPresets = <(String, PaintScheme)>[
  ('原厂', PaintScheme.original),
  (
    '熊猫',
    _scheme(
      shell: 0xfff4f4f0,
      frame: 0xff1c1c1e,
      shin: 0xff1c1c1e,
      servo: 0xff1c1c1e,
    ),
  ),
  (
    '赛博',
    _scheme(
      shell: 0xff1b1f2a,
      frame: 0xff00e5ff,
      thigh: 0xffff2e88,
      shin: 0xff1b1f2a,
      servo: 0xff00e5ff,
      finish: PaintFinish.gloss,
      servoFinish: PaintFinish.glow,
    ),
  ),
  (
    '迷彩',
    _scheme(
      shell: 0xff5b6b3a,
      bottom: 0xff3f4a2a,
      frame: 0xff2f3324,
      thigh: 0xff8a7a52,
      shin: 0xff3f4a2a,
      servo: 0xff2f3324,
    ),
  ),
  (
    '糖果',
    _scheme(
      shell: 0xffffb3c7,
      frame: 0xfffff1a8,
      thigh: 0xffa8e6ff,
      shin: 0xffc7b8ff,
      servo: 0xffffffff,
      finish: PaintFinish.gloss,
    ),
  ),
  (
    '黄金',
    _scheme(
      shell: 0xffd4a537,
      frame: 0xff2a2420,
      servo: 0xff2a2420,
      finish: PaintFinish.metal,
    ),
  ),
  (
    '小蛛橙',
    _scheme(
      shell: 0xfff28c28,
      bottom: 0xff26282c,
      frame: 0xff26282c,
      shin: 0xff26282c,
      servo: 0xff26282c,
      finish: PaintFinish.gloss,
    ),
  ),
];

/// The saved paint job, shared by every robot model view.
class PaintStore extends ValueNotifier<PaintScheme> {
  PaintStore._() : super(PaintScheme.original);

  static final shared = PaintStore._();

  static const _key = 'paint_scheme';

  Future<void>? _loading;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await AppDatabase.shared.setting(_key);
      if (raw != null) value = PaintScheme.fromJson(jsonDecode(raw));
    } catch (error) {
      debugPrint('Paint scheme: $error');
    }
  }

  Future<void> save(PaintScheme scheme) async {
    value = scheme;
    await AppDatabase.shared.setSetting(_key, jsonEncode(scheme.toJson()));
  }
}
