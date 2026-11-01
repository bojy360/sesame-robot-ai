import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';
import '../sketch/pixel_sketch.dart';
import 'doodle.dart';
import 'doodle_artist.dart';

/// The robot screen's background behind a picture (RGB), the dark grey the
/// drawing prompt promises.
const doodleScreenBackground = 0x2a2a2a;

/// Mirrors the picture [artist] is drawing onto the robot's screen
/// (`canvas` capability), pixel changes batched every [interval]. The
/// screen joins when the first stroke lands (or on connecting mid-picture)
/// and keeps the finished picture up for [hold].
class DoodleMirror {
  DoodleMirror({
    required this.ble,
    required this.artist,
    this.interval = const Duration(milliseconds: 150),
    this.hold = const Duration(seconds: 10),
  });

  final BleRobotController ble;
  final DoodleArtist artist;
  final Duration interval;
  final Duration hold;

  static final _colors = {
    for (final c in pixelPalette) c.symbol: c.color.toARGB32() & 0xffffff,
  };

  /// What the robot's screen shows, `y * 16 + x` → symbol; null while the
  /// screen is not following the drawing.
  List<String>? _shown;
  Timer? _timer;
  Future<void>? _sending;

  void init() => artist.addListener(_onArtist);

  void dispose() {
    artist.removeListener(_onArtist);
    _timer?.cancel();
  }

  void _onArtist() {
    if (artist.phase == DoodlePhase.planning) return;
    if (_shown == null && artist.phase == DoodlePhase.idle) return;
    _timer ??= Timer(artist.busy ? interval : Duration.zero, _flush);
  }

  Future<void> _flush() async {
    _timer = null;
    // One batch at a time; changes made meanwhile go in the next one.
    if (_sending case final sending?) {
      await sending;
      _onArtist();
      return;
    }
    final done = Completer<void>();
    _sending = done.future;
    try {
      await _send();
    } catch (e) {
      // The robot left or cannot show it; the drawing goes on in the App.
      debugPrint('Doodle mirror: $e');
      _shown = null;
    } finally {
      _sending = null;
      done.complete();
    }
  }

  Future<void> _send() async {
    final finished = artist.phase == DoodlePhase.idle;
    if (!ble.connected || !ble.supportsCanvas) {
      _shown = null;
      return;
    }
    var shown = _shown;
    if (shown == null) {
      if (finished) return;
      await ble.canvasClear(doodleScreenBackground);
      shown = _shown = List.filled(doodleSize * doodleSize, emptySymbol);
    }
    final cells = List.of(artist.cells);
    final changed = <String, List<int>>{};
    for (var i = 0; i < cells.length; i++) {
      if (cells[i] != shown[i]) (changed[cells[i]] ??= []).add(i);
    }
    for (final MapEntry(key: symbol, value: indexes) in changed.entries) {
      await ble.canvasPaint(_colors[symbol] ?? doodleScreenBackground, indexes);
      for (final i in indexes) {
        shown[i] = symbol;
      }
    }
    if (finished) {
      _shown = null;
      await ble.canvasShow(duration: hold);
    }
  }
}
