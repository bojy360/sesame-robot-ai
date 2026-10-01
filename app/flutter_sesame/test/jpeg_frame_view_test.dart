import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_sesame/camera/jpeg_frame_view.dart';
import 'package:flutter_test/flutter_test.dart';

/// An encoded test frame whose width identifies it (PNG decodes through the
/// same codec path as the robot's JPEGs).
Future<Uint8List> frameOfWidth(int width) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), 4),
    ui.Paint()..color = const ui.Color(0xFF3080FF),
  );
  final image = await recorder.endRecording().toImage(width, 4);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<void> settle(JpegFrameDecoder decoder, int width) async {
  for (var i = 0; i < 200 && decoder.image?.width != width; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('decodes only the newest of frames arriving faster', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final frames = [for (var w = 1; w <= 40; w++) await frameOfWidth(w)];
      final decoder = JpegFrameDecoder();
      frames.forEach(decoder.add);
      await settle(decoder, 40);
      expect(decoder.image?.width, 40, reason: 'shows the newest frame');
      // The first frame starts decoding at once; the rest wait and are
      // replaced, so only a few are decoded instead of all 40.
      expect(decoder.decodedFrames, lessThan(5));
      decoder.dispose();
      expect(decoder.image, isNull);
      decoder.add(frames.first);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(decoder.image, isNull, reason: 'ignores frames after dispose');
    });
  });

  testWidgets('skips a corrupt frame and shows the next one', (tester) async {
    await tester.runAsync(() async {
      final decoder = JpegFrameDecoder();
      decoder.add(Uint8List.fromList([0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(decoder.image, isNull);
      decoder.add(await frameOfWidth(7));
      await settle(decoder, 7);
      expect(decoder.image?.width, 7);
      decoder.dispose();
    });
  });

  testWidgets('the view shows the decoded frame', (tester) async {
    final decoder = JpegFrameDecoder();
    await tester.pumpWidget(Center(child: JpegFrameView(decoder: decoder)));
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNull);
    await tester.runAsync(() async {
      decoder.add(await frameOfWidth(12));
      await settle(decoder, 12);
    });
    await tester.pump();
    expect(tester.widget<RawImage>(find.byType(RawImage)).image?.width, 12);
    await tester.pumpWidget(const SizedBox());
    decoder.dispose();
    await tester.pump();
  });
}
