import 'package:flutter/material.dart';

import 'pixel_sketch.dart';

/// A small, read-only rendering of 16 pixel rows (as made by
/// [PixelSketch.toGrid]); empty pixels show [background].
class PixelPreview extends StatelessWidget {
  const PixelPreview({
    super.key,
    required this.rows,
    required this.size,
    required this.background,
  });

  final List<String> rows;
  final double size;
  final Color background;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _PreviewPainter(rows, background),
  );
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.rows, this.background);

  final List<String> rows;
  final Color background;

  static final _colors = {for (final c in pixelPalette) c.symbol: c.color};

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / PixelSketch.size;
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final fill = Paint();
    for (var y = 0; y < rows.length && y < PixelSketch.size; y++) {
      final row = rows[y];
      for (var x = 0; x < row.length && x < PixelSketch.size; x++) {
        final color = _colors[row[x]];
        if (color == null) continue;
        fill.color = color;
        canvas.drawRect(
          Rect.fromLTWH(x * cell, y * cell, cell + 0.5, cell + 0.5),
          fill,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.rows != rows || old.background != background;
}
