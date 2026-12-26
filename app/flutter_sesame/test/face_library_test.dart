import 'dart:convert';
import 'dart:io';

import 'package:flutter_sesame/face_library.dart';
import 'package:flutter_sesame/robot_pose.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final library = FaceLibrary.parse(File(FaceLibrary.asset).readAsStringSync());

  test('frames are full 128x64 1-bit bitmaps', () {
    expect((library.width, library.height), (128, 64));
    for (final entry in library.faces.entries) {
      expect(entry.value.frames, isNotEmpty, reason: entry.key);
      for (final frame in entry.value.frames) {
        expect(frame.length, 128 * 64 ~/ 8, reason: entry.key);
      }
    }
  });

  test('every picker face exists and has a label', () {
    expect(pickerFaces.first, 'clock');
    for (final face in pickerFaces) {
      if (face != 'clock') {
        expect(library.faces, contains(face));
      }
      expect(robotLabel(face), isNot(face), reason: '$face has no label');
    }
  });

  test('every face used by a firmware motion can be shown', () {
    final motions =
        jsonDecode(File('assets/motions/motions.json').readAsStringSync())
            as Map<String, dynamic>;
    for (final motion in (motions['motions'] as Map).values) {
      for (final event in motion['face'] as List) {
        expect(library.faces, contains(canonicalFace(event[1] as String)));
      }
    }
    expect(library.faces, contains(canonicalFace('stand')));
  });
}
