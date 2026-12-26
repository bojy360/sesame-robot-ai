import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'robot_pose.dart';

/// Faces offered by the face picker, in display order: desk clock first, then
/// moods and the faces the firmware shows during motions.
const pickerFaces = [
  'clock',
  'idle',
  'happy',
  'love',
  'excited',
  'cute',
  'surprised',
  'confused',
  'thinking',
  'brainstorm',
  'sad',
  'angry',
  'sleepy',
  'rest',
  'walk',
  'dance',
  'wave',
  'swim',
  'point',
  'pushup',
  'bow',
  'shake',
  'shrug',
  'crab',
  'worm',
  'freaky',
  'dead',
];

/// Colour of lit OLED pixels, matching the 3D viewer's simulated screen.
const oledColor = Color(0xFF9FE8FF);

/// Firmware face name resolution (`FindFace()`): `stand` shows `idle` and
/// `default` shows `rest`.
String canonicalFace(String name) => switch (name) {
  'stand' => 'idle',
  'default' || 'defualt' => 'rest',
  _ => name,
};

/// One firmware OLED face: image2cpp 1-bit frames, row-major, MSB first.
class FaceBitmap {
  FaceBitmap({required this.fps, required this.frames});

  final int fps;
  final List<Uint8List> frames;
}

/// Firmware faces exported by `web_viewer/export_faces.mjs` from
/// `firmware/face-bitmaps.h`; shared with the 3D viewer.
class FaceLibrary {
  FaceLibrary._(this.width, this.height, this.faces);

  static const asset = 'assets/viewer/faces.json';

  final int width, height;
  final Map<String, FaceBitmap> faces;

  static Future<FaceLibrary>? _cached;
  static Future<FaceLibrary> load() =>
      _cached ??= rootBundle.loadString(asset).then(parse);

  static FaceLibrary parse(String json) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    return FaceLibrary._(data['width'] as int, data['height'] as int, {
      for (final entry in (data['faces'] as Map<String, dynamic>).entries)
        entry.key: FaceBitmap(
          fps: entry.value['fps'] as int,
          frames: [
            for (final frame in entry.value['frames'] as List)
              base64Decode(frame as String),
          ],
        ),
    });
  }
}

/// Draws one face frame like the robot's OLED.
class FacePreview extends StatelessWidget {
  const FacePreview({super.key, required this.library, required this.face});

  final FaceLibrary library;
  final String face;

  @override
  Widget build(BuildContext context) {
    final bitmap = library.faces[canonicalFace(face)];
    return AspectRatio(
      aspectRatio: library.width / library.height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(4),
        ),
        child: bitmap == null
            ? null
            : CustomPaint(
                painter: _FacePainter(
                  bitmap.frames.first,
                  library.width,
                  library.height,
                ),
              ),
      ),
    );
  }
}

class _FacePainter extends CustomPainter {
  _FacePainter(this.bits, this.width, this.height);

  final Uint8List bits;
  final int width, height;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / width;
    final path = Path();
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (bits[y * (width ~/ 8) + (x >> 3)] & (0x80 >> (x & 7)) != 0) {
          path.addRect(Rect.fromLTWH(x * scale, y * scale, scale, scale));
        }
      }
    }
    canvas.drawPath(path, Paint()..color = oledColor);
  }

  @override
  bool shouldRepaint(_FacePainter old) => old.bits != bits;
}

/// Bottom sheet listing [pickerFaces] with OLED previews; returns the chosen
/// face name, or `null` when dismissed.
Future<String?> showFacePicker(BuildContext context, {String? current}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) =>
          _FacePicker(current: current == null ? null : canonicalFace(current)),
    );

class _FacePicker extends StatelessWidget {
  const _FacePicker({this.current});

  final String? current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text('表情', style: theme.textTheme.titleMedium),
          ),
          Expanded(
            child: FutureBuilder<FaceLibrary>(
              future: FaceLibrary.load(),
              builder: (context, snapshot) {
                final library = snapshot.data;
                if (library == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return GridView.extent(
                  maxCrossAxisExtent: 130,
                  childAspectRatio: 1.25,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: [
                    for (final face in pickerFaces)
                      if (face == 'clock' || library.faces.containsKey(face))
                        _FaceTile(
                          library: library,
                          face: face,
                          selected: face == current,
                        ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _FaceTile extends StatelessWidget {
  const _FaceTile({
    required this.library,
    required this.face,
    required this.selected,
  });

  final FaceLibrary library;
  final String face;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primaryContainer
          : scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: selected
            ? BorderSide(color: scheme.primary, width: 2)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.pop(context, face),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(child: ColorFacePreview(face: face)),
              const SizedBox(height: 6),
              Text(robotLabel(face), maxLines: 1),
            ],
          ),
        ),
      ),
    );
  }
}

/// Visual spec matching `firmware/espidf/main/color_face.cpp` for picker tiles.
class _ColorSpec {
  const _ColorSpec(
    this.top,
    this.bottom, {
    this.shape = 'round',
    this.w = 62,
    this.h = 78,
    this.radius = 0.34,
    this.lidTop = 0,
    this.lidSlope = 0,
    this.lidBottom = 0,
    this.blush = false,
    this.tear = false,
    this.zzz = false,
    this.sweat = false,
    this.sparkle = false,
    this.omouth = false,
    this.dots = false,
    this.highlight = false,
  });

  final Color top;
  final Color bottom;
  final String shape;
  final double w, h, radius, lidTop, lidSlope, lidBottom;
  final bool blush, tear, zzz, sweat, sparkle, omouth, dots, highlight;
}

const _colorSpecs = <String, _ColorSpec>{
  'idle': _ColorSpec(Color(0xFF5AF0FF), Color(0xFF1C8CFF)),
  'happy': _ColorSpec(
    Color(0xFFFFF07A),
    Color(0xFFFFAA1E),
    w: 64,
    h: 74,
    radius: 0.38,
    lidBottom: 0.55,
    blush: true,
  ),
  'love': _ColorSpec(
    Color(0xFFFF8CC0),
    Color(0xFFFF2E72),
    shape: 'heart',
    w: 68,
    h: 62,
    blush: true,
    sparkle: true,
  ),
  'excited': _ColorSpec(
    Color(0xFFFFE066),
    Color(0xFFFF7A00),
    shape: 'star',
    w: 74,
    h: 74,
    sparkle: true,
  ),
  'cute': _ColorSpec(
    Color(0xFF9CF6FF),
    Color(0xFF40A8FF),
    w: 72,
    h: 86,
    radius: 0.42,
    blush: true,
    sparkle: true,
    highlight: true,
  ),
  'surprised': _ColorSpec(
    Color(0xFFF2FDFF),
    Color(0xFF7FD6FF),
    w: 72,
    h: 86,
    radius: 0.5,
    omouth: true,
    highlight: true,
  ),
  'confused': _ColorSpec(
    Color(0xFFC4AEFF),
    Color(0xFF7656FF),
    w: 58,
    h: 74,
    sweat: true,
  ),
  'thinking': _ColorSpec(
    Color(0xFF7CF5D8),
    Color(0xFF18A99A),
    w: 60,
    h: 72,
    lidTop: 0.22,
    lidSlope: -0.15,
    dots: true,
  ),
  'brainstorm': _ColorSpec(
    Color(0xFF7CF5D8),
    Color(0xFF18A99A),
    w: 60,
    h: 72,
    lidTop: 0.22,
    lidSlope: -0.15,
    dots: true,
    sparkle: true,
  ),
  'sad': _ColorSpec(
    Color(0xFF8CB8FF),
    Color(0xFF3A5BFF),
    w: 60,
    h: 66,
    lidTop: 0.3,
    lidSlope: -0.45,
    tear: true,
  ),
  'angry': _ColorSpec(
    Color(0xFFFF6A50),
    Color(0xFFD81E1E),
    w: 62,
    h: 64,
    radius: 0.3,
    lidTop: 0.34,
    lidSlope: 0.55,
  ),
  'sleepy': _ColorSpec(
    Color(0xFF8FA6FF),
    Color(0xFF4A5CC8),
    w: 62,
    h: 70,
    lidTop: 0.55,
    lidSlope: -0.1,
    zzz: true,
  ),
  'rest': _ColorSpec(
    Color(0xFF7C93FF),
    Color(0xFF3E52BE),
    shape: 'arcDown',
    w: 58,
    h: 40,
    zzz: true,
  ),
  'walk': _ColorSpec(
    Color(0xFF5AF0FF),
    Color(0xFF1C8CFF),
    w: 62,
    h: 74,
    lidTop: 0.12,
  ),
  'dance': _ColorSpec(
    Color(0xFFFF6AD5),
    Color(0xFF7A5CFF),
    shape: 'arcUp',
    w: 64,
    h: 50,
    sparkle: true,
  ),
  'wave': _ColorSpec(
    Color(0xFFFFF07A),
    Color(0xFFFFAA1E),
    w: 62,
    h: 74,
    radius: 0.36,
    lidBottom: 0.45,
    blush: true,
  ),
  'swim': _ColorSpec(
    Color(0xFF6AF7EA),
    Color(0xFF1E7DFF),
    w: 60,
    h: 70,
    radius: 0.4,
  ),
  'point': _ColorSpec(
    Color(0xFF5AF0FF),
    Color(0xFF1C8CFF),
    w: 58,
    h: 74,
    lidTop: 0.1,
  ),
  'pushup': _ColorSpec(
    Color(0xFFFFC14D),
    Color(0xFFFF6A13),
    w: 66,
    h: 52,
    radius: 0.3,
    lidTop: 0.25,
    lidSlope: 0.35,
  ),
  'bow': _ColorSpec(
    Color(0xFFFFF07A),
    Color(0xFFFFAA1E),
    shape: 'arcUp',
    w: 58,
    h: 40,
    blush: true,
  ),
  'shake': _ColorSpec(
    Color(0xFFF2FDFF),
    Color(0xFF88D8FF),
    w: 50,
    h: 50,
    radius: 0.5,
    sweat: true,
  ),
  'shrug': _ColorSpec(
    Color(0xFFC4AEFF),
    Color(0xFF7656FF),
    w: 60,
    h: 70,
    lidTop: 0.28,
    lidSlope: -0.2,
    sweat: true,
  ),
  'crab': _ColorSpec(
    Color(0xFFFF9566),
    Color(0xFFFF3A2A),
    w: 70,
    h: 44,
    radius: 0.45,
  ),
  'worm': _ColorSpec(
    Color(0xFFF09CFF),
    Color(0xFF9B4BE0),
    w: 54,
    h: 66,
    radius: 0.5,
  ),
  'freaky': _ColorSpec(
    Color(0xFFD6FF4A),
    Color(0xFF5FC800),
    w: 68,
    h: 80,
    radius: 0.5,
  ),
  'dead': _ColorSpec(
    Color(0xFFD2D9E2),
    Color(0xFF7C8796),
    shape: 'cross',
    w: 58,
    h: 58,
  ),
};

/// Draws a glowing colour-screen preview of [face] for the expression picker.
class ColorFacePreview extends StatelessWidget {
  const ColorFacePreview({super.key, required this.face});

  final String face;

  @override
  Widget build(BuildContext context) {
    final canonical = canonicalFace(face);
    final spec = _colorSpecs[canonical] ?? _colorSpecs['idle']!;
    return AspectRatio(
      aspectRatio: 1.5,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF090D1A), Color(0xFF02040A)],
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: canonical == 'clock'
            ? const _ClockFacePreview()
            : CustomPaint(painter: _ColorFacePainter(spec)),
      ),
    );
  }
}

class _ClockFacePreview extends StatelessWidget {
  const _ClockFacePreview();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final h = constraints.maxHeight;
      final eyeW = (h * 0.14).clamp(5.0, 12.0);
      final eyeH = (h * 0.17).clamp(6.0, 14.0);
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _miniEye(eyeW, eyeH),
              SizedBox(width: eyeW * 1.4),
              _miniEye(eyeW, eyeH),
            ],
          ),
          SizedBox(height: (h * 0.06).clamp(2.0, 6.0)),
          Text(
            '12:30',
            style: TextStyle(
              color: const Color(0xFFE6FAFF),
              fontSize: (h * 0.34).clamp(11.0, 22.0),
              fontWeight: FontWeight.w700,
              height: 1.0,
              letterSpacing: 0.8,
              shadows: const [Shadow(color: Color(0xAA40D8FF), blurRadius: 6)],
            ),
          ),
          SizedBox(height: (h * 0.08).clamp(2.0, 5.0)),
          Container(
            width: constraints.maxWidth * 0.56,
            height: 2.5,
            decoration: BoxDecoration(
              color: const Color(0xFF20304A),
              borderRadius: BorderRadius.circular(2),
            ),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.6,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF5AF0FF),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  static Widget _miniEye(double w, double h) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(w * 0.45),
      gradient: const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF5AF0FF), Color(0xFF1C8CFF)],
      ),
    ),
  );
}

class _ColorFacePainter extends CustomPainter {
  _ColorFacePainter(this.spec);

  final _ColorSpec spec;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / 200;
    final cy = size.height / 2;
    final spacing = 48 * scale;
    final rectAll = Offset.zero & size;
    final eyePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [spec.top, spec.bottom],
      ).createShader(rectAll);
    final glowPaint = Paint()
      ..color = Color.lerp(spec.top, spec.bottom, 0.5)!.withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);

    for (final side in const [-1.0, 1.0]) {
      final cx = size.width / 2 + side * spacing;
      final ew = spec.w * scale;
      final eh = spec.h * scale;
      final eyeRect = Rect.fromCenter(
        center: Offset(cx, cy),
        width: ew,
        height: eh,
      );
      if (spec.shape == 'heart') {
        final p = Path()
          ..moveTo(cx, cy + eh * 0.42)
          ..cubicTo(
            cx - ew * 0.72,
            cy + eh * 0.04,
            cx - ew * 0.62,
            cy - eh * 0.62,
            cx,
            cy - eh * 0.16,
          )
          ..cubicTo(
            cx + ew * 0.62,
            cy - eh * 0.62,
            cx + ew * 0.72,
            cy + eh * 0.04,
            cx,
            cy + eh * 0.42,
          );
        canvas.drawPath(p, glowPaint);
        canvas.drawPath(p, eyePaint);
      } else if (spec.shape == 'star') {
        final p = Path();
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? ew * 0.54 : ew * 0.24;
          final a = -1.5708 + i * 0.6283185;
          final x = cx + r * _cos(a);
          final y = cy + r * _sin(a);
          if (i == 0) {
            p.moveTo(x, y);
          } else {
            p.lineTo(x, y);
          }
        }
        p.close();
        canvas.drawPath(p, glowPaint);
        canvas.drawPath(p, eyePaint);
      } else if (spec.shape == 'cross') {
        final l = ew * 0.36;
        final stroke = Paint()
          ..color = spec.top
          ..strokeWidth = (ew * 0.2).clamp(2.0, 5.0)
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(cx - l, cy - l), Offset(cx + l, cy + l), stroke);
        canvas.drawLine(Offset(cx - l, cy + l), Offset(cx + l, cy - l), stroke);
      } else if (spec.shape == 'arcUp' || spec.shape == 'arcDown') {
        final sweep = spec.shape == 'arcUp' ? -3.14159 : 3.14159;
        final stroke = Paint()
          ..style = PaintingStyle.stroke
          ..color = spec.top
          ..strokeWidth = (ew * 0.16).clamp(2.0, 4.5)
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(eyeRect, 0, sweep, false, stroke);
      } else {
        final rr = RRect.fromRectAndRadius(
          eyeRect,
          Radius.circular(spec.radius * (ew < eh ? ew : eh)),
        );
        canvas.save();
        canvas.clipRRect(rr);
        if (spec.lidTop > 0 || spec.lidSlope != 0) {
          final p = Path()..addRect(eyeRect);
          final yL =
              eyeRect.top + eh * spec.lidTop - eh * spec.lidSlope * 0.45 * side;
          final yR =
              eyeRect.top + eh * spec.lidTop + eh * spec.lidSlope * 0.45 * side;
          final mask = Path()
            ..moveTo(eyeRect.left - 2, yL)
            ..lineTo(eyeRect.right + 2, yR)
            ..lineTo(eyeRect.right + 2, eyeRect.bottom + 2)
            ..lineTo(eyeRect.left - 2, eyeRect.bottom + 2)
            ..close();
          canvas.clipPath(mask);
          p.reset();
        }
        canvas.drawRRect(rr, glowPaint);
        canvas.drawRRect(rr, eyePaint);
        if (spec.lidBottom > 0) {
          final cutPaint = Paint()..color = const Color(0xFF050812);
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(cx, eyeRect.bottom + eh * 0.25),
              width: ew * 1.4,
              height: eh * 1.2 * spec.lidBottom,
            ),
            cutPaint,
          );
        }
        if (spec.highlight) {
          canvas.drawCircle(
            Offset(cx - ew * 0.18, cy - eh * 0.2),
            ew * 0.14,
            Paint()..color = Colors.white.withValues(alpha: 0.9),
          );
        }
        canvas.restore();
      }
      if (spec.blush) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(cx + side * 6 * scale, cy + eh * 0.65),
            width: 34 * scale,
            height: 15 * scale,
          ),
          Paint()..color = const Color(0xCCFF6EA5),
        );
      }
    }
    if (spec.tear) {
      canvas.drawCircle(
        Offset(size.width / 2 + spacing + 14 * scale, cy + 44 * scale),
        6 * scale,
        Paint()..color = const Color(0xFF78C8FF),
      );
    }
    if (spec.sweat) {
      canvas.drawCircle(
        Offset(size.width / 2 + spacing + 32 * scale, cy - 28 * scale),
        6.5 * scale,
        Paint()..color = const Color(0xFF96E1FF),
      );
    }
    if (spec.omouth) {
      canvas.drawCircle(
        Offset(size.width / 2, cy + 56 * scale),
        9 * scale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * scale
          ..color = spec.top,
      );
    }
    if (spec.dots) {
      for (var i = 0; i < 3; i++) {
        canvas.drawCircle(
          Offset(size.width * 0.72 + i * 11 * scale, size.height * 0.24),
          3.5 * scale,
          Paint()..color = spec.top.withValues(alpha: 0.45 + i * 0.25),
        );
      }
    }
    if (spec.zzz) {
      final tp = TextPainter(
        text: TextSpan(
          text: 'zZ',
          style: TextStyle(
            color: const Color(0xFFAFBCFF),
            fontSize: (26 * scale).clamp(9.0, 14.0),
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width * 0.74, size.height * 0.1));
    }
    if (spec.sparkle) {
      canvas.drawCircle(
        Offset(size.width * 0.16, size.height * 0.24),
        4 * scale,
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );
    }
  }

  static double _cos(double a) => switch (a) {
    _ => _taylorCos(a),
  };

  static double _sin(double a) => _taylorCos(a - 1.57079632679);

  static double _taylorCos(double x) {
    const twoPi = 6.28318530718;
    x %= twoPi;
    if (x > 3.14159265359) x -= twoPi;
    if (x < -3.14159265359) x += twoPi;
    final x2 = x * x;
    return 1 - x2 / 2 + x2 * x2 / 24 - x2 * x2 * x2 / 720;
  }

  @override
  bool shouldRepaint(_ColorFacePainter old) => old.spec != spec;
}
