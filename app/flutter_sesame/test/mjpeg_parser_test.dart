import 'dart:convert';

import 'package:flutter_sesame/camera/mjpeg_parser.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _part(List<int> jpeg) => [
  ...ascii.encode(
    '\r\n--sesameframe\r\nContent-Type: image/jpeg\r\n'
    'Content-Length: ${jpeg.length}\r\n\r\n',
  ),
  ...jpeg,
];

void main() {
  const first = [0xFF, 0xD8, 0x01, 0xFF, 0x00, 0x02, 0xFF, 0xD9];
  const second = [0xFF, 0xD8, 0x03, 0x04, 0xFF, 0xD9];

  test('splits frames and skips multipart headers', () {
    final parser = MjpegParser();
    final frames = parser.add([..._part(first), ..._part(second)]);
    expect(frames, [first, second]);
  });

  test('reassembles frames split across chunks, even inside a marker', () {
    final parser = MjpegParser();
    final bytes = [..._part(first), ..._part(second)];
    final frames = [
      for (final byte in bytes) ...parser.add([byte]),
    ];
    expect(frames, [first, second]);
  });

  test('keeps frames intact when the buffer grows and is reused', () {
    final parser = MjpegParser();
    final big = [0xFF, 0xD8, ...List.filled(200 * 1024, 0x42), 0xFF, 0xD9];
    final frames = <List<int>>[];
    final bytes = [..._part(big), ..._part(first), ..._part(big)];
    for (var at = 0; at < bytes.length; at += 1460) {
      frames.addAll(
        parser.add(bytes.sublist(at, (at + 1460).clamp(0, bytes.length))),
      );
    }
    expect(frames, [big, first, big]);
  });

  test('drops a frame that exceeds the size limit', () {
    final parser = MjpegParser(maxFrameBytes: 16);
    expect(parser.add([0xFF, 0xD8, ...List.filled(32, 0x11)]), isEmpty);
    expect(parser.add(_part(second)), [second]);
  });
}
