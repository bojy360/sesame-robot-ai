import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';
import '../motion_library.dart';
import '../rps/gesture_recognizer.dart';
import 'camera_rotation.dart';
import 'wave_detector.dart';

enum WaveStatus {
  /// Recognizer not ready (loading, or it failed to start).
  starting,

  /// Watching the stream, no hand in view.
  watching,

  /// A hand is in view.
  handSeen,

  /// The robot is waving back; recognition pauses so its own motion (the
  /// camera moves with it) is not taken for a wave.
  responding,

  unavailable,
}

/// Phone-side "brain" for greeting: runs the MediaPipe gesture recognizer on
/// frames from the robot's camera stream and, when someone waves, makes the
/// robot wave back over BLE with a happy face.
class WaveResponder {
  WaveResponder({
    required this.ble,
    HandGestureRecognizer? recognizer,
    WaveDetector? detector,
  }) : _recognizer = recognizer ?? HandGestureRecognizer(),
       _detector = detector ?? WaveDetector();

  final BleRobotController ble;
  final HandGestureRecognizer _recognizer;
  final WaveDetector _detector;
  final _clock = Stopwatch()..start();

  final status = ValueNotifier<WaveStatus>(WaveStatus.starting);

  /// Reported once per wave, e.g. to show a toast; the argument says
  /// whether the robot was told to wave back.
  void Function(bool responded)? onWave;

  bool _ready = false;
  bool _busy = false;
  bool _closed = false;
  int _pausedUntilMs = 0;
  int _waveDurationMs = 3680;
  Timer? _resumeTimer;

  /// Pause after the robot's wave ends before watching again.
  static const _settleMs = 1500;

  Future<void> start() async {
    try {
      await _recognizer.open();
      if (_closed) {
        await _recognizer.close();
        return;
      }
      _ready = true;
      status.value = WaveStatus.watching;
    } catch (error) {
      debugPrint('wave recognizer unavailable: $error');
      if (!_closed) status.value = WaveStatus.unavailable;
      return;
    }
    try {
      final library = await MotionLibrary.load();
      _waveDurationMs = library.motions['wave']?.durationMs ?? _waveDurationMs;
    } catch (_) {
      // Keep the default duration.
    }
  }

  /// Feeds the newest stream frame. Frames arriving while the previous one
  /// is still being recognized are dropped, so recognition never lags.
  Future<void> addFrame(Uint8List jpeg) async {
    if (!_ready || _busy || _closed) return;
    final now = _clock.elapsedMilliseconds;
    if (now < _pausedUntilMs) return;
    _busy = true;
    try {
      final result = await _recognizer.recognizeJpeg(
        jpeg,
        rotation: CameraRotation.shared.degrees,
      );
      if (_closed || _clock.elapsedMilliseconds < _pausedUntilMs) return;
      final x = result?.x;
      final hand = result == null || x == null
          ? null
          : HandSample(
              timeMs: now,
              x: x,
              openPalm: result.category == 'Open_Palm',
            );
      status.value = hand == null ? WaveStatus.watching : WaveStatus.handSeen;
      if (_detector.add(now, hand)) await _respond();
    } catch (error) {
      debugPrint('wave recognition failed: $error');
    } finally {
      _busy = false;
    }
  }

  Future<void> _respond() async {
    final connected = ble.connected;
    // Without a robot to move there is no self-motion to wait out.
    final pauseMs = connected ? _waveDurationMs + _settleMs : _settleMs;
    _pausedUntilMs = _clock.elapsedMilliseconds + pauseMs;
    _detector.reset();
    status.value = WaveStatus.responding;
    _resumeTimer?.cancel();
    _resumeTimer = Timer(Duration(milliseconds: pauseMs), () {
      if (!_closed) status.value = WaveStatus.watching;
    });
    var responded = false;
    if (connected) {
      try {
        await ble.control(command: 'wave', face: 'happy');
        responded = true;
      } catch (error) {
        debugPrint('wave response failed: $error');
      }
    }
    onWave?.call(responded);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _resumeTimer?.cancel();
    // `status` is left undisposed: a widget may still be listening to it
    // until its next rebuild.
    if (_ready) await _recognizer.close();
  }
}
