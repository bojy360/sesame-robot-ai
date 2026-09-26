import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

/// Top gesture of the hand in one frame.
class GestureResult {
  const GestureResult(this.category, this.score);

  /// MediaPipe category, e.g. `Closed_Fist`, `Victory`, `Open_Palm`, `None`.
  final String category;
  final double score;
}

/// MediaPipe gesture recognizer running natively (Android
/// `GestureChannel.kt`, iOS `GesturePlugin.swift`) on camera frames.
class HandGestureRecognizer {
  static const _channel = MethodChannel('sesame/gesture');
  static const modelAsset = 'assets/models/gesture_recognizer.task';

  /// Image stream format the native side expects.
  static ImageFormatGroup get imageFormat =>
      Platform.isIOS ? ImageFormatGroup.bgra8888 : ImageFormatGroup.nv21;

  Future<void> open() async {
    final data = await rootBundle.load(modelAsset);
    await _channel.invokeMethod<void>('init', {
      'model': data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    });
  }

  /// [rotation] is the clockwise rotation in degrees that makes the frame
  /// upright. Returns `null` when no hand is in the frame.
  Future<GestureResult?> recognize(CameraImage image, int rotation) async {
    final plane = image.planes.first;
    final result = await _channel
        .invokeMapMethod<String, Object?>('recognize', {
          'bytes': plane.bytes,
          'width': image.width,
          'height': image.height,
          'bytesPerRow': plane.bytesPerRow,
          'rotation': rotation,
        });
    if (result == null) return null;
    return GestureResult(
      result['category'] as String,
      (result['score'] as num).toDouble(),
    );
  }

  Future<void> close() => _channel.invokeMethod<void>('close');
}
