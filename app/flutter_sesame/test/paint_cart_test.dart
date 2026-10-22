import 'dart:ui';

import 'package:flutter_sesame/paint/paint_cart.dart';
import 'package:flutter_sesame/paint/paint_scheme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final orange = PartPaint(const Color(0xfff28c28), PaintFinish.gloss);
  final painted = PaintScheme.original
      .withPart(PaintPart.top, orange)
      .withPart(PaintPart.thigh, orange);

  test('only recolored parts go in, a robot\'s worth each', () {
    expect(recoloredParts(PaintScheme.original), isEmpty);
    final items = recoloredParts(painted);
    expect(
      [for (final item in items) item.part],
      [PaintPart.top, PaintPart.thigh],
    );
    expect(items.last.count, 4);
    expect(items.last.price, 4 * unitPrice(PaintPart.thigh, PaintFinish.gloss));
  });

  test('the same part and paint add up on one line', () async {
    final cart = PaintCart.shared;
    await cart.load();
    await cart.clear();
    await cart.addAll(recoloredParts(painted));
    await cart.addAll(recoloredParts(painted));
    expect(cart.value, hasLength(2));
    expect(cart.value.last.count, 8);
    await cart.setCount(0, 0);
    expect([for (final item in cart.value) item.part], [PaintPart.thigh]);
    expect(cart.total, cart.value.single.price);
    await cart.clear();
  });
}
