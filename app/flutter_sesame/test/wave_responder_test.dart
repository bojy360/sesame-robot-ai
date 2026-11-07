import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_sesame/camera/wave_responder.dart';
import 'package:flutter_sesame/rps/gesture_recognizer.dart';
import 'package:flutter_test/flutter_test.dart';

/// Returns scripted hand positions, one per recognized frame.
class _ScriptedRecognizer implements HandGestureRecognizer {
  _ScriptedRecognizer(this.xs);

  final List<double?> xs;
  var calls = 0;
  var closed = false;

  @override
  Future<void> open() async {}

  @override
  Future<GestureResult?> recognizeJpeg(
    Uint8List jpeg, {
    int rotation = 0,
  }) async {
    final x = calls < xs.length ? xs[calls] : null;
    calls++;
    return x == null ? null : GestureResult('Open_Palm', 0.9, x: x, y: 0.5);
  }

  @override
  Future<GestureResult?> recognize(CameraImage image, int rotation) =>
      throw UnimplementedError();

  @override
  Future<void> close() async => closed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a wave is reported, then recognition pauses', () async {
    final ble = BleRobotController();
    final recognizer = _ScriptedRecognizer([0.5, 0.65, 0.45, 0.65, 0.4]);
    final responder = WaveResponder(ble: ble, recognizer: recognizer);
    final waves = <bool>[];
    responder.onWave = waves.add;
    await responder.start();
    expect(responder.status.value, WaveStatus.watching);

    final frame = Uint8List(4);
    for (var i = 0; i < 4; i++) {
      await responder.addFrame(frame);
    }
    // Not connected over BLE, so the robot could not wave back.
    expect(waves, [false]);
    expect(responder.status.value, WaveStatus.responding);

    // Frames during the pause are not even recognized.
    await responder.addFrame(frame);
    expect(recognizer.calls, 4);

    await responder.close();
    expect(recognizer.closed, isTrue);
    ble.dispose();
  });

  test('a hand without swinging only shows as seen', () async {
    final ble = BleRobotController();
    final responder = WaveResponder(
      ble: ble,
      recognizer: _ScriptedRecognizer([0.5, 0.51, 0.5]),
    );
    var waves = 0;
    responder.onWave = (_) => waves++;
    await responder.start();
    for (var i = 0; i < 3; i++) {
      await responder.addFrame(Uint8List(4));
    }
    expect(waves, 0);
    expect(responder.status.value, WaveStatus.handSeen);
    await responder.close();
    ble.dispose();
  });
}
