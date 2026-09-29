import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'robot_pose.dart';

/// Faces offered by the face picker, in display order: moods first, then the
/// faces the firmware shows during motions.
const pickerFaces = [
  'idle', 'happy', 'love', 'excited', 'cute', 'surprised', 'confused', //
  'thinking', 'brainstorm', 'sad', 'angry', 'sleepy', 'rest', 'walk', 'dance',
  'wave',
  'swim', 'point', 'pushup', 'bow', 'shake', 'shrug', 'crab', 'worm',
  'freaky', 'dead',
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
      showDragHandle: true,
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
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              '切换表情',
              style: theme.textTheme.titleLarge?.copyWith(fontSize: 15),
            ),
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
                      if (library.faces.containsKey(face))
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
              FacePreview(library: library, face: face),
              const SizedBox(height: 6),
              Text(robotLabel(face), maxLines: 1),
            ],
          ),
        ),
      ),
    );
  }
}
