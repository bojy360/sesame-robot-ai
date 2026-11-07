import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'camera_rotation.dart';

/// Decodes the newest JPEG of a live stream for [JpegFrameView].
///
/// `Image.memory` puts every frame into the global image cache (about
/// 1.2 MB decoded per 640x480 frame, kept until the cache's 100 MB limit)
/// and starts a decode for each one even when decoding falls behind, so a
/// stream of 15-25 fps gradually starved the app until the UI froze. This
/// decodes one frame at a time, skips frames that arrived meanwhile (only
/// the newest matters) and frees each picture once the next one is shown.
class JpegFrameDecoder extends ChangeNotifier {
  ui.Image? _image;
  Uint8List? _pending;
  bool _decoding = false;
  bool _disposed = false;

  /// The latest decoded frame, or null before the first one.
  ui.Image? get image => _image;

  /// Frames actually decoded and shown, for tests and diagnostics.
  int decodedFrames = 0;

  /// Queues [jpeg] for display, replacing a queued frame not yet decoded.
  void add(Uint8List jpeg) {
    if (_disposed) return;
    _pending = jpeg;
    if (!_decoding) unawaited(_decodeQueued());
  }

  Future<void> _decodeQueued() async {
    _decoding = true;
    while (_pending != null && !_disposed) {
      final bytes = _pending!;
      _pending = null;
      ui.Image decoded;
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        codec.dispose();
        decoded = frame.image;
      } catch (_) {
        continue; // A corrupt frame: wait for the next one.
      }
      if (_disposed) {
        decoded.dispose();
        break;
      }
      final previous = _image;
      _image = decoded;
      decodedFrames++;
      notifyListeners();
      // Free the old picture after the frame that replaces it is drawn.
      if (previous != null) _disposeAfterFrame(previous);
    }
    _decoding = false;
  }

  static void _disposeAfterFrame(ui.Image image) {
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => image.dispose())
      ..scheduleFrame();
  }

  @override
  void dispose() {
    _disposed = true;
    _pending = null;
    final image = _image;
    _image = null;
    if (image != null) _disposeAfterFrame(image);
    super.dispose();
  }
}

/// Shows [decoder]'s latest frame turned clockwise by [quarterTurns],
/// scaled like `Image` with [fit]. [BoxFit.cover] fills the space, cropping.
class JpegFrameView extends StatelessWidget {
  const JpegFrameView({
    super.key,
    required this.decoder,
    this.fit = BoxFit.contain,
    this.quarterTurns = 0,
  });

  final JpegFrameDecoder decoder;
  final BoxFit fit;
  final int quarterTurns;

  @override
  Widget build(BuildContext context) {
    final view = ListenableBuilder(
      listenable: decoder,
      builder: (context, _) => RotatedBox(
        quarterTurns: quarterTurns,
        child: RawImage(image: decoder.image, fit: fit),
      ),
    );
    return fit == BoxFit.cover ? SizedBox.expand(child: view) : view;
  }
}

/// The robot camera's [JpegFrameView], turned by the saved
/// [CameraRotation]. With [fillWhenSideways] a picture turned by 90 or 270
/// degrees fills the (landscape) space instead of leaving bars beside it.
class RobotCameraFrameView extends StatefulWidget {
  const RobotCameraFrameView({
    super.key,
    required this.decoder,
    this.fillWhenSideways = false,
  });

  final JpegFrameDecoder decoder;
  final bool fillWhenSideways;

  @override
  State<RobotCameraFrameView> createState() => _RobotCameraFrameViewState();
}

class _RobotCameraFrameViewState extends State<RobotCameraFrameView> {
  @override
  void initState() {
    super.initState();
    CameraRotation.shared.load();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: CameraRotation.shared,
    builder: (context, turns, _) => JpegFrameView(
      decoder: widget.decoder,
      quarterTurns: turns,
      fit: widget.fillWhenSideways && turns.isOdd
          ? BoxFit.cover
          : BoxFit.contain,
    ),
  );
}
