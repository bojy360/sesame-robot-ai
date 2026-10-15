import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../sketch/pixel_sketch.dart';
import 'paint_scheme.dart';

enum StickerKind { emoji, text, pixels }

/// What a decal shows: an emoji, a short text in [color], or a 16×16 pixel
/// picture ([rows] of [pixelPalette] symbols, as `PixelSketch.toGrid`).
@immutable
class Sticker {
  const Sticker.emoji(String this.value)
    : kind = StickerKind.emoji,
      color = null,
      rows = const [];

  const Sticker.text(String this.value, Color this.color)
    : kind = StickerKind.text,
      rows = const [];

  const Sticker.pixels(this.rows)
    : kind = StickerKind.pixels,
      value = null,
      color = null;

  static const maxText = 6;

  final StickerKind kind;
  final String? value;
  final Color? color;
  final List<String> rows;

  Sticker withColor(Color color) =>
      kind == StickerKind.text ? Sticker.text(value!, color) : this;

  Map<String, Object> toJson() => switch (kind) {
    StickerKind.emoji => {'kind': 'emoji', 'value': value!},
    StickerKind.text => {
      'kind': 'text',
      'value': value!,
      'color': colorToHex(color!),
    },
    StickerKind.pixels => {'kind': 'pixels', 'rows': rows},
  };

  /// What the viewer draws: pixel stickers carry their palette's colors.
  Map<String, Object> toViewerJson() => kind == StickerKind.pixels
      ? {
          ...toJson(),
          'palette': {
            for (final c in pixelPalette) c.symbol: colorToHex(c.color),
          },
        }
      : toJson();

  static Sticker? fromJson(Object? json) {
    if (json is! Map) return null;
    final value = json['value'];
    switch (json['kind']) {
      case 'emoji' when value is String && value.isNotEmpty:
        return Sticker.emoji(value);
      case 'text' when value is String && value.isNotEmpty:
        final color = colorFromHex(json['color']);
        if (color == null) return null;
        return Sticker.text(
          String.fromCharCodes(value.runes.take(maxText)),
          color,
        );
      case 'pixels':
        final rows = json['rows'];
        if (rows is! List || rows.length != PixelSketch.size) return null;
        if (rows.any((r) => r is! String || r.length != PixelSketch.size)) {
          return null;
        }
        return Sticker.pixels(List.unmodifiable(rows.cast<String>()));
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is Sticker &&
      other.kind == kind &&
      other.value == value &&
      other.color?.toARGB32() == color?.toARGB32() &&
      listEquals(other.rows, rows);

  @override
  int get hashCode =>
      Object.hash(kind, value, color?.toARGB32(), Object.hashAll(rows));
}

/// A sticker projected onto one mesh of the model. [point] and [normal] are
/// in that mesh's local space, so the decal follows the leg it is on;
/// [size] is in metres (the model's world units) and [angle] in degrees.
@immutable
class Decal {
  const Decal({
    required this.id,
    required this.mesh,
    required this.point,
    required this.normal,
    required this.sticker,
    this.size = defaultSize,
    this.angle = 0,
  });

  static const minSize = 0.006;
  static const maxSize = 0.04;
  static const defaultSize = 0.016;

  final String id;

  /// glTF node name of the mesh, e.g. `Top-Cover-Enclosed-v117`.
  final String mesh;
  final List<double> point;
  final List<double> normal;
  final Sticker sticker;
  final double size;
  final double angle;

  Decal copyWith({Sticker? sticker, double? size, double? angle}) => Decal(
    id: id,
    mesh: mesh,
    point: point,
    normal: normal,
    sticker: sticker ?? this.sticker,
    size: size ?? this.size,
    angle: angle ?? this.angle,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'mesh': mesh,
    'p': point,
    'n': normal,
    'size': size,
    'angle': angle,
    'sticker': sticker.toJson(),
  };

  Map<String, Object> toViewerJson() => {
    ...toJson(),
    'sticker': sticker.toViewerJson(),
  };

  static List<double>? _vector(Object? json) {
    if (json is! List || json.length != 3 || json.any((v) => v is! num)) {
      return null;
    }
    return List.unmodifiable([for (final v in json) (v as num).toDouble()]);
  }

  static Decal? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final mesh = json['mesh'];
    final point = _vector(json['p']);
    final normal = _vector(json['n']);
    final sticker = Sticker.fromJson(json['sticker']);
    if (id is! String || mesh is! String) return null;
    if (point == null || normal == null || sticker == null) return null;
    final size = json['size'];
    final angle = json['angle'];
    return Decal(
      id: id,
      mesh: mesh,
      point: point,
      normal: normal,
      sticker: sticker,
      size: size is num ? size.toDouble().clamp(minSize, maxSize) : defaultSize,
      angle: angle is num ? angle.toDouble() % 360 : 0,
    );
  }

  /// A new decal from the viewer's `place:` message, or null if malformed.
  static Decal? placed(Object? json, Sticker sticker, {required String id}) {
    if (json is! Map) return null;
    return Decal.fromJson({...json, 'id': id, 'sticker': sticker.toJson()});
  }

  @override
  bool operator ==(Object other) =>
      other is Decal &&
      other.id == id &&
      other.mesh == mesh &&
      listEquals(other.point, point) &&
      listEquals(other.normal, normal) &&
      other.sticker == sticker &&
      other.size == size &&
      other.angle == angle;

  @override
  int get hashCode => Object.hash(
    id,
    mesh,
    Object.hashAll(point),
    Object.hashAll(normal),
    sticker,
    size,
    angle,
  );
}

/// Built-in emoji stickers.
const emojiStickers = [
  '⭐', '❤️', '⚡', '🔥', '🌸', '🐾', '👀', '😎', //
  '🍀', '🌈', '💀', '🎯', '🦴', '🚀', '👑', '🐼',
];
