import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_sesame/paint/paint_scheme.dart';
import 'package:flutter_test/flutter_test.dart';

/// The glTF JSON chunk of the bundled model.
Map<String, dynamic> _gltf() {
  final bytes = File('assets/models/sesame_robot.glb').readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  final length = data.getUint32(12, Endian.little);
  return jsonDecode(utf8.decode(bytes.sublist(20, 20 + length)))
      as Map<String, dynamic>;
}

int _srgbByte(num linear) {
  final c = linear <= 0.0031308
      ? linear * 12.92
      : 1.055 * pow(linear, 1 / 2.4) - 0.055;
  return (c * 255).round();
}

void main() {
  test('schemes survive a JSON round trip', () {
    for (final (name, scheme) in paintPresets) {
      final json = jsonDecode(jsonEncode(scheme.toJson()));
      expect(PaintScheme.fromJson(json), scheme, reason: name);
    }
  });

  test('broken or missing entries fall back to the original look', () {
    expect(PaintScheme.fromJson(null), PaintScheme.original);
    expect(PaintScheme.fromJson({'parts': 3}), PaintScheme.original);
    final scheme = PaintScheme.fromJson({
      'parts': {
        'top': {'color': '#ff0000', 'finish': 'metal'},
        'frame': {'color': 'red'},
        'shin': {'color': '#00ff00', 'finish': 'chrome'},
      },
    });
    expect(
      scheme[PaintPart.top],
      const PartPaint(Color(0xffff0000), PaintFinish.metal),
    );
    expect(scheme[PaintPart.frame], PaintScheme.original[PaintPart.frame]);
    expect(scheme[PaintPart.shin], const PartPaint(Color(0xff00ff00)));
  });

  test('hex colors are #rrggbb', () {
    expect(colorToHex(const Color(0xff0a0b0c)), '#0a0b0c');
    expect(colorFromHex('#0A0B0C'), const Color(0xff0a0b0c));
    expect(colorFromHex('#0a0b0'), isNull);
  });

  test('preset names are unique and the original comes first', () {
    final names = paintPresets.map((p) => p.$1).toList();
    expect(names.toSet().length, names.length);
    expect(paintPresets.first.$2, PaintScheme.original);
  });

  test('the original look matches the model materials', () {
    final materials = {
      for (final m in _gltf()['materials'] as List)
        m['name'] as String:
            (m['pbrMetallicRoughness'] as Map)['baseColorFactor'] as List,
    };
    void expectMaterial(PaintPart part, String material) {
      final factor = materials[material]!;
      final color = PaintScheme.original[part].color.toARGB32();
      expect(
        [(color >> 16) & 0xff, (color >> 8) & 0xff, color & 0xff],
        [for (final c in factor.take(3)) _srgbByte(c as num)],
        reason: part.name,
      );
    }

    for (final part in [
      PaintPart.top,
      PaintPart.bottom,
      PaintPart.thigh,
      PaintPart.shin,
    ]) {
      expectMaterial(part, 'Printed_shell_light_gray');
    }
    expectMaterial(PaintPart.frame, 'Frame_graphite');
    expectMaterial(PaintPart.servo, 'Servo_L1');
  });

  test('the viewer knows every part and covers every printed part', () {
    final viewer = File('web_viewer/src/viewer.js').readAsStringSync();
    for (final part in PaintPart.values) {
      expect(viewer, contains("'${part.name}'"), reason: part.name);
    }
    for (final finish in PaintFinish.values) {
      expect(viewer, contains('${finish.name}: {'), reason: finish.name);
    }
    final stls = [
      for (final node in _gltf()['nodes'] as List)
        if ((node['extras'] as Map?)?['source_stl'] case final String stl) stl,
    ];
    expect(stls, hasLength(11));
    const patterns = [
      '^Top-Cover',
      '^Bottom-Cover',
      '^Internal-Frame',
      '^[LR][12]-',
      '^[LR][34]-',
    ];
    for (final pattern in patterns) {
      expect(viewer, contains('/$pattern/'), reason: pattern);
    }
    for (final stl in stls) {
      expect(
        patterns.where((p) => RegExp(p).hasMatch(stl)),
        hasLength(1),
        reason: stl,
      );
    }
  });
}
