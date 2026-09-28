import 'dart:typed_data';

/// Splits an MJPEG (multipart/x-mixed-replace) byte stream into JPEG frames
/// by their start (FF D8) and end (FF D9) markers. The part headers and
/// boundaries between frames are skipped. Inside JPEG entropy data 0xFF is
/// always followed by 0x00, so FF D9 only appears at the end of a frame.
class MjpegParser {
  MjpegParser({this.maxFrameBytes = 2 * 1024 * 1024});

  /// A frame without an end marker within this size is dropped.
  final int maxFrameBytes;

  Uint8List _buffer = Uint8List(0);

  /// Index of the current frame's FF D8, or -1 while looking for one.
  int _start = -1;

  /// Where the next marker search resumes.
  int _scanFrom = 0;

  /// Feeds [chunk] and returns the frames it completed, oldest first.
  List<Uint8List> add(List<int> chunk) {
    final merged = Uint8List(_buffer.length + chunk.length)
      ..setAll(0, _buffer)
      ..setAll(_buffer.length, chunk);
    _buffer = merged;
    final frames = <Uint8List>[];
    while (true) {
      if (_start < 0) {
        final start = _find(0xD8, _scanFrom);
        if (start < 0) {
          // Keep a trailing 0xFF that may begin the next marker.
          _drop(_buffer.isEmpty ? 0 : _buffer.length - 1);
          _scanFrom = 0;
          return frames;
        }
        _drop(start);
        _start = 0;
        _scanFrom = 2;
      }
      final end = _find(0xD9, _scanFrom);
      if (end < 0) {
        if (_buffer.length > maxFrameBytes) {
          _buffer = Uint8List(0);
          _start = -1;
          _scanFrom = 0;
        } else {
          _scanFrom = _buffer.length > 1 ? _buffer.length - 1 : 0;
        }
        return frames;
      }
      frames.add(Uint8List.sublistView(_buffer, 0, end + 2));
      _drop(end + 2);
      _start = -1;
      _scanFrom = 0;
    }
  }

  /// Index of the 0xFF of the next `FF <marker>` at or after [from], or -1.
  int _find(int marker, int from) {
    for (var i = from; i + 1 < _buffer.length; i++) {
      if (_buffer[i] == 0xFF && _buffer[i + 1] == marker) return i;
    }
    return -1;
  }

  void _drop(int count) {
    _buffer = Uint8List.fromList(Uint8List.sublistView(_buffer, count));
  }
}
