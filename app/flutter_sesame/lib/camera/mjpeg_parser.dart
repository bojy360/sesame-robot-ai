import 'dart:typed_data';

/// Splits an MJPEG (multipart/x-mixed-replace) byte stream into JPEG frames
/// by their start (FF D8) and end (FF D9) markers. The part headers and
/// boundaries between frames are skipped. Inside JPEG entropy data 0xFF is
/// always followed by 0x00, so FF D9 only appears at the end of a frame.
///
/// Chunks are appended to one growing buffer and each byte is scanned once,
/// so a frame costs one copy in and one copy out however finely the
/// network splits it.
class MjpegParser {
  MjpegParser({this.maxFrameBytes = 2 * 1024 * 1024});

  /// A frame without an end marker within this size is dropped.
  final int maxFrameBytes;

  Uint8List _buffer = Uint8List(64 * 1024);

  /// Bytes of [_buffer] in use.
  int _length = 0;

  /// Whether [_buffer] starts with the current frame's FF D8.
  bool _inFrame = false;

  /// Where the next marker search resumes.
  int _scanFrom = 0;

  /// Feeds [chunk] and returns the frames it completed, oldest first.
  List<Uint8List> add(List<int> chunk) {
    _append(chunk);
    final frames = <Uint8List>[];
    while (true) {
      if (!_inFrame) {
        final start = _find(0xD8, _scanFrom);
        if (start < 0) {
          // Keep a trailing 0xFF that may begin the next marker.
          _drop(_length == 0 ? 0 : _length - 1);
          _scanFrom = 0;
          return frames;
        }
        _drop(start);
        _inFrame = true;
        _scanFrom = 2;
      }
      final end = _find(0xD9, _scanFrom);
      if (end < 0) {
        if (_length > maxFrameBytes) {
          _length = 0;
          _inFrame = false;
          _scanFrom = 0;
        } else {
          _scanFrom = _length > 1 ? _length - 1 : 0;
        }
        return frames;
      }
      frames.add(
        Uint8List.fromList(Uint8List.sublistView(_buffer, 0, end + 2)),
      );
      _drop(end + 2);
      _inFrame = false;
      _scanFrom = 0;
    }
  }

  void _append(List<int> chunk) {
    final needed = _length + chunk.length;
    if (needed > _buffer.length) {
      var capacity = _buffer.length * 2;
      while (capacity < needed) {
        capacity *= 2;
      }
      _buffer = Uint8List(capacity)..setRange(0, _length, _buffer);
    }
    _buffer.setRange(_length, needed, chunk);
    _length = needed;
  }

  /// Index of the 0xFF of the next `FF <marker>` at or after [from], or -1.
  int _find(int marker, int from) {
    final buffer = _buffer;
    final last = _length - 1;
    for (var i = from; i < last; i++) {
      if (buffer[i] == 0xFF && buffer[i + 1] == marker) return i;
    }
    return -1;
  }

  /// Removes the first [count] bytes; the rest moves to the front.
  void _drop(int count) {
    if (count == 0) return;
    _buffer.setRange(0, _length - count, _buffer, count);
    _length -= count;
  }
}
