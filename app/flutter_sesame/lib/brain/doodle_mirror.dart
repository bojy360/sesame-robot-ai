import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';
import '../memory/mind_store.dart';
import '../sketch/pixel_sketch.dart';
import 'doodle.dart';
import 'doodle_artist.dart';

/// The robot screen's background behind a picture (RGB), the dark grey the
/// drawing prompt promises.
const doodleScreenBackground = 0x2a2a2a;

/// Keeps the robot's screen (`canvas` capability) showing what the home
/// page's picture bubble shows: the picture [artist] is drawing, pixel by
/// pixel from its first stroke, then the finished picture until the owner
/// closes the bubble (`store.hideDoodle`), when the robot goes back to its
/// idle face. Pixel changes are batched every [interval]. While the next
/// picture is still being planned the screen keeps the last one.
class DoodleMirror {
  DoodleMirror({
    required this.ble,
    required this.artist,
    required this.store,
    this.interval = const Duration(milliseconds: 150),
  });

  final BleRobotController ble;
  final DoodleArtist artist;
  final MindStore store;
  final Duration interval;

  static final _colors = {
    for (final c in pixelPalette) c.symbol: c.color.toARGB32() & 0xffffff,
  };

  /// What the robot's screen shows, `y * 16 + x` → symbol; null while it
  /// shows no picture.
  List<String>? _shown;
  Timer? _timer;
  Future<void>? _sending;

  void init() {
    artist.addListener(_schedule);
    store.addListener(_schedule);
    ble.addListener(_onBle);
    _schedule();
  }

  void dispose() {
    artist.removeListener(_schedule);
    store.removeListener(_schedule);
    ble.removeListener(_onBle);
    _timer?.cancel();
  }

  void _onBle() {
    // A new connection starts from the robot's idle face.
    if (!ble.connected) _shown = null;
    _schedule();
  }

  /// The picture the screen should show, or null for none; [_keep] while
  /// the next picture is being planned.
  List<String>? get _target {
    switch (artist.phase) {
      case DoodlePhase.drawing:
        return List.of(artist.cells);
      case DoodlePhase.planning:
        return _shown == null ? null : _keep;
      case DoodlePhase.idle:
        final doodle = store.doodle;
        if (doodle == null || store.doodleHidden) return null;
        return doodle.rows.join().split('');
    }
  }

  static const _keep = <String>[];

  void _schedule() => _timer ??= Timer(interval, _flush);

  Future<void> _flush() async {
    _timer = null;
    // One batch at a time; changes made meanwhile go in the next one.
    if (_sending case final sending?) {
      await sending;
      _schedule();
      return;
    }
    final done = Completer<void>();
    _sending = done.future;
    try {
      await _send();
    } catch (e) {
      // The robot left or cannot show it; the next change starts over.
      debugPrint('Doodle mirror: $e');
      _shown = null;
    } finally {
      _sending = null;
      done.complete();
    }
  }

  Future<void> _send() async {
    if (!ble.connected || !ble.supportsCanvas) {
      _shown = null;
      return;
    }
    final target = _target;
    if (identical(target, _keep)) return;
    if (target == null) {
      if (_shown == null) return;
      _shown = null;
      await ble.canvasClose();
      return;
    }
    var shown = _shown;
    if (shown == null) {
      await ble.canvasClear(doodleScreenBackground);
      shown = _shown = List.filled(doodleSize * doodleSize, emptySymbol);
    }
    final changed = <String, List<int>>{};
    for (var i = 0; i < target.length; i++) {
      if (target[i] != shown[i]) (changed[target[i]] ??= []).add(i);
    }
    for (final MapEntry(key: symbol, value: indexes) in changed.entries) {
      await ble.canvasPaint(_colors[symbol] ?? doodleScreenBackground, indexes);
      for (final i in indexes) {
        shown[i] = symbol;
      }
    }
  }
}
