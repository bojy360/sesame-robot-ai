import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/app_database.dart';
import 'paint_scheme.dart';

/// How many of each part one robot has.
const partCount = {
  PaintPart.top: 1,
  PaintPart.bottom: 1,
  PaintPart.frame: 1,
  PaintPart.thigh: 4,
  PaintPart.shin: 4,
  PaintPart.servo: 8,
};

/// Placeholder prices in fen (分) per piece until the shop exists.
const _basePrice = {
  PaintPart.top: 1500,
  PaintPart.bottom: 1200,
  PaintPart.frame: 1800,
  PaintPart.thigh: 600,
  PaintPart.shin: 600,
  PaintPart.servo: 1200,
};

const _finishExtra = {
  PaintFinish.matte: 0,
  PaintFinish.gloss: 200,
  PaintFinish.metal: 500,
  PaintFinish.glow: 400,
};

int unitPrice(PaintPart part, PaintFinish finish) =>
    _basePrice[part]! + _finishExtra[finish]!;

/// `¥12.50` from fen.
String formatPrice(int fen) => '¥${(fen / 100).toStringAsFixed(2)}';

/// One line of the cart: [count] pieces of [part] in [paint].
@immutable
class CartItem {
  const CartItem(this.part, this.paint, this.count);

  final PaintPart part;
  final PartPaint paint;
  final int count;

  int get price => unitPrice(part, paint.finish) * count;

  bool sameKind(CartItem other) => other.part == part && other.paint == paint;

  CartItem withCount(int count) => CartItem(part, paint, count);

  Map<String, Object> toJson() => {
    'part': part.name,
    'paint': paint.toJson(),
    'count': count,
  };

  static CartItem? fromJson(Object? json) {
    if (json is! Map) return null;
    final part = PaintPart.byName('${json['part']}');
    final paint = PartPaint.fromJson(json['paint']);
    final count = json['count'];
    if (part == null || paint == null || count is! int || count < 1) {
      return null;
    }
    return CartItem(part, paint, count);
  }
}

/// The parts of [scheme] that differ from the factory colors, one robot's
/// worth each.
List<CartItem> recoloredParts(PaintScheme scheme) => [
  for (final part in PaintPart.values)
    if (scheme[part] != PaintScheme.original[part])
      CartItem(part, scheme[part], partCount[part]!),
];

/// The paint shop cart, saved on the phone.
class PaintCart extends ValueNotifier<List<CartItem>> {
  PaintCart._() : super(const []);

  static final shared = PaintCart._();

  static const _key = 'paint_cart_v1';

  Future<void>? _loading;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await AppDatabase.shared.setting(_key);
      if (raw == null) return;
      final list = jsonDecode(raw);
      value = List.unmodifiable([
        if (list is List)
          for (final item in list) ?CartItem.fromJson(item),
      ]);
    } catch (error) {
      debugPrint('Paint cart: $error');
    }
  }

  int get pieces => value.fold(0, (sum, item) => sum + item.count);
  int get total => value.fold(0, (sum, item) => sum + item.price);

  /// Adds [items], merging each into a line of the same part and paint.
  Future<void> addAll(List<CartItem> items) {
    final next = [...value];
    for (final item in items) {
      final index = next.indexWhere(item.sameKind);
      if (index < 0) {
        next.add(item);
      } else {
        next[index] = next[index].withCount(next[index].count + item.count);
      }
    }
    return _save(next);
  }

  /// Sets line [index] to [count] pieces; 0 removes it.
  Future<void> setCount(int index, int count) => _save([
    for (final (i, item) in value.indexed)
      if (i != index) item else if (count > 0) item.withCount(count),
  ]);

  Future<void> clear() => _save(const []);

  Future<void> _save(List<CartItem> items) async {
    value = List.unmodifiable(items);
    await AppDatabase.shared.setSetting(
      _key,
      jsonEncode([for (final item in items) item.toJson()]),
    );
  }
}
