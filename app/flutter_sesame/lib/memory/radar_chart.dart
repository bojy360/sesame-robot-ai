import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Radar chart of values in 0–1, one axis per label, first axis at the top.
class RadarChart extends StatelessWidget {
  const RadarChart({super.key, required this.labels, required this.values});

  final List<String> labels;
  final List<double> values;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AspectRatio(
      aspectRatio: 1.25,
      child: CustomPaint(
        painter: _RadarPainter(
          labels: labels,
          values: values,
          grid: theme.colorScheme.outlineVariant,
          fill: theme.colorScheme.primary,
          text: theme.textTheme.bodySmall!.copyWith(
            color: theme.colorScheme.onSurface,
          ),
          muted: theme.textTheme.labelSmall!.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.labels,
    required this.values,
    required this.grid,
    required this.fill,
    required this.text,
    required this.muted,
  });

  final List<String> labels;
  final List<double> values;
  final Color grid;
  final Color fill;
  final TextStyle text;
  final TextStyle muted;

  @override
  void paint(Canvas canvas, Size size) {
    final n = labels.length;
    if (n < 3) return;
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2 - 34;
    Offset point(int i, double r) {
      final angle = -math.pi / 2 + 2 * math.pi * i / n;
      return center + Offset(math.cos(angle), math.sin(angle)) * r;
    }

    final gridPaint = Paint()
      ..color = grid
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var ring = 1; ring <= 4; ring++) {
      final path = Path();
      for (var i = 0; i < n; i++) {
        final p = point(i, radius * ring / 4);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path..close(), gridPaint);
    }
    for (var i = 0; i < n; i++) {
      canvas.drawLine(center, point(i, radius), gridPaint);
    }

    final shape = Path();
    for (var i = 0; i < n; i++) {
      final p = point(i, radius * values[i].clamp(0, 1));
      i == 0 ? shape.moveTo(p.dx, p.dy) : shape.lineTo(p.dx, p.dy);
    }
    shape.close();
    canvas
      ..drawPath(shape, Paint()..color = fill.withValues(alpha: 0.28))
      ..drawPath(
        shape,
        Paint()
          ..color = fill
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round,
      );
    final dot = Paint()..color = fill;
    for (var i = 0; i < n; i++) {
      canvas.drawCircle(point(i, radius * values[i].clamp(0, 1)), 3, dot);
    }

    for (var i = 0; i < n; i++) {
      final painter = TextPainter(
        text: TextSpan(
          children: [
            TextSpan(text: labels[i], style: text),
            TextSpan(text: '\n${(values[i] * 100).round()}', style: muted),
          ],
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout();
      final anchor = point(i, radius + 20);
      painter.paint(
        canvas,
        anchor - Offset(painter.width / 2, painter.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      old.values != values || old.grid != grid || old.fill != fill;
}
