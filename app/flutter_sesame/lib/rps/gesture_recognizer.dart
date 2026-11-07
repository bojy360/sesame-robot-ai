import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

/// Top gesture of the hand in one frame.
class GestureResult {
  const GestureResult(this.category, this.score, {this.x, this.y});

  factory GestureResult.fromMap(Map<String, Object?> map) => GestureResult(
    map['category'] as String,
    (map['score'] as num).toDouble(),
    x: (map['x'] as num?)?.toDouble(),
    y: (map['y'] as num?)?.toDouble(),
  );

  /// MediaPipe category, e.g. `Closed_Fist`, `Victory`, `Open_Palm`, `None`.
  final String category;
  final double score;

  /// Hand centre, 0..1 of the upright frame; `null` without landmarks.
  final double? x;
  final double? y;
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
    return result == null ? null : GestureResult.fromMap(result);
  }

  /// Recognizes a JPEG frame, e.g. from the robot's camera stream, that
  /// [rotation] degrees clockwise make upright. Returns `null` when no hand
  /// is in the frame.
  Future<GestureResult?> recognizeJpeg(
    Uint8List jpeg, {
    int rotation = 0,
  }) async {
    final result = await _channel.invokeMapMethod<String, Object?>(
      'recognizeJpeg',
      {'bytes': jpeg, 'rotation': rotation},
    );
    return result == null ? null : GestureResult.fromMap(result);
  }

  Future<void> close() => _channel.invokeMethod<void>('close');
}
