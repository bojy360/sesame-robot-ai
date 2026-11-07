import CoreVideo
import Flutter
import MediaPipeTasksVision
import UIKit

/// MediaPipe gesture recognizer behind the `sesame/gesture` method channel.
/// Frames arrive as BGRA from the `camera` plugin (`recognize`) or as JPEG
/// from the robot's camera stream (`recognizeJpeg`); recognition runs on one
/// background queue in video mode and replies on the main queue.
final class GesturePlugin: NSObject, FlutterPlugin {
  private let queue = DispatchQueue(label: "sesame.gesture")
  private var recognizer: GestureRecognizer?
  private var lastTimestamp = 0

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "sesame/gesture", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(GesturePlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "init":
      guard let model = args["model"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "bad_args", message: "model missing", details: nil))
        return
      }
      run(result) {
        try self.open(model.data)
        return nil
      }
    case "recognize":
      guard let bytes = args["bytes"] as? FlutterStandardTypedData,
        let width = args["width"] as? Int,
        let height = args["height"] as? Int,
        let bytesPerRow = args["bytesPerRow"] as? Int
      else {
        result(FlutterError(code: "bad_args", message: "frame missing", details: nil))
        return
      }
      let rotation = args["rotation"] as? Int ?? 0
      run(result) {
        try self.recognize(
          bgra: bytes.data, width: width, height: height, bytesPerRow: bytesPerRow,
          rotation: rotation)
      }
    case "recognizeJpeg":
      guard let bytes = args["bytes"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "bad_args", message: "frame missing", details: nil))
        return
      }
      let rotation = args["rotation"] as? Int ?? 0
      run(result) {
        guard let image = UIImage(data: bytes.data) else { throw GestureError.invalidJpeg }
        return try self.recognize(
          try MPImage(uiImage: image, orientation: self.orientation(rotation)))
      }
    case "close":
      run(result) {
        self.recognizer = nil
        return nil
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func run(_ result: @escaping FlutterResult, _ block: @escaping () throws -> Any?) {
    queue.async {
      do {
        let value = try block()
        DispatchQueue.main.async { result(value) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "gesture", message: "\(error)", details: nil))
        }
      }
    }
  }

  private func open(_ model: Data) throws {
    recognizer = nil
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("gesture_recognizer.task")
    try model.write(to: url, options: .atomic)
    let options = GestureRecognizerOptions()
    options.baseOptions.modelAssetPath = url.path
    options.runningMode = .video
    options.numHands = 1
    recognizer = try GestureRecognizer(options: options)
  }

  /// Returns the top gesture of the first hand, or nil when no hand is seen.
  private func recognize(
    bgra: Data, width: Int, height: Int, bytesPerRow: Int, rotation: Int
  ) throws -> [String: Any]? {
    let image = try MPImage(
      pixelBuffer: try pixelBuffer(bgra, width: width, height: height, bytesPerRow: bytesPerRow),
      orientation: orientation(rotation))
    return try recognize(image)
  }

  /// Top gesture of the first hand plus the hand's centre (mean of its
  /// landmarks, 0...1 of the upright image), or nil when no hand is seen.
  private func recognize(_ image: MPImage) throws -> [String: Any]? {
    guard let recognizer else { throw GestureError.notInitialized }
    // Video mode requires strictly increasing timestamps.
    let timestamp = max(Int(ProcessInfo.processInfo.systemUptime * 1000), lastTimestamp + 1)
    lastTimestamp = timestamp
    let result = try recognizer.recognize(videoFrame: image, timestampInMilliseconds: timestamp)
    guard let gesture = result.gestures.first?.first else { return nil }
    var values: [String: Any] = [
      "category": gesture.categoryName ?? "", "score": Double(gesture.score),
    ]
    if let landmarks = result.landmarks.first, !landmarks.isEmpty {
      let count = Double(landmarks.count)
      values["x"] = landmarks.reduce(0) { $0 + Double($1.x) } / count
      values["y"] = landmarks.reduce(0) { $0 + Double($1.y) } / count
    }
    return values
  }

  private func pixelBuffer(
    _ bgra: Data, width: Int, height: Int, bytesPerRow: Int
  ) throws -> CVPixelBuffer {
    var created: CVPixelBuffer?
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &created)
    guard status == kCVReturnSuccess, let buffer = created else {
      throw GestureError.pixelBuffer(status)
    }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let destination = CVPixelBufferGetBaseAddress(buffer) else {
      throw GestureError.pixelBuffer(status)
    }
    let destinationStride = CVPixelBufferGetBytesPerRow(buffer)
    bgra.withUnsafeBytes { source in
      guard let base = source.baseAddress else { return }
      for row in 0..<height {
        memcpy(
          destination + row * destinationStride, base + row * bytesPerRow,
          min(width * 4, bytesPerRow))
      }
    }
    return buffer
  }

  /// Clockwise rotation that makes the frame upright.
  private func orientation(_ degrees: Int) -> UIImage.Orientation {
    switch degrees {
    case 90: return .right
    case 180: return .down
    case 270: return .left
    default: return .up
    }
  }
}

private enum GestureError: Error {
  case notInitialized
  case invalidJpeg
  case pixelBuffer(CVReturn)
}
