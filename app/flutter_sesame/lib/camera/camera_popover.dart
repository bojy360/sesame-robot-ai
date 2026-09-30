import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ble/ble_robot_controller.dart';
import 'camera_stream_page.dart';

const _arrowWidth = 16.0;
const _arrowHeight = 8.0;
const _margin = 12.0;

/// Non-modal live camera bubble under [anchor] (the camera icon's rect in
/// the coordinates of the enclosing full-screen [Stack]), with its arrow
/// pointing at the icon. The rest of the page stays usable; only the close
/// button (or fullscreen, which moves the video to its own page) calls
/// [onClose]. The stream stops when the bubble is removed.
class CameraPopover extends StatefulWidget {
  const CameraPopover({
    super.key,
    required this.anchor,
    required this.ble,
    required this.onClose,
  });

  final Rect anchor;
  final BleRobotController ble;
  final VoidCallback onClose;

  @override
  State<CameraPopover> createState() => _CameraPopoverState();
}

class _CameraPopoverState extends State<CameraPopover> {
  static const _headerHeight = 36.0;
  static const _minWidth = 180.0;
  static const _minVideoHeight = 100.0;

  /// Video area size; kept for the app session so a resized bubble reopens
  /// at the same size.
  static Size? _savedSize;

  Size? _size;

  /// Bubble size and finger position when the current resize drag began.
  Size? _dragStartSize;
  Offset? _dragStartPosition;

  Rect get _anchor => widget.anchor;

  /// Largest width and video height that stay on screen.
  Size _maxSize(Size screen, EdgeInsets padding) => Size(
    screen.width - 2 * _margin,
    screen.height -
        padding.bottom -
        _anchor.bottom -
        _arrowHeight -
        _headerHeight -
        _margin,
  );

  Size _clamp(Size size, Size max) => Size(
    size.width.clamp(_minWidth, math.max(_minWidth, max.width)).toDouble(),
    size.height
        .clamp(_minVideoHeight, math.max(_minVideoHeight, max.height))
        .toDouble(),
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screen = media.size;
    final max = _maxSize(screen, media.padding);
    // Default: 60 % of the screen width, 4:3 like the OV2640 frames.
    final initialWidth = math.min(screen.width * 0.6, 280.0);
    final size = _clamp(
      _size ?? _savedSize ?? Size(initialWidth, initialWidth * 3 / 4),
      max,
    );
    // The right edge stays just past the icon; the bubble grows leftwards
    // and downwards from the bottom-left resize handle.
    final right = math.min(_anchor.center.dx + 32, screen.width - _margin);
    final left = math.max(_margin, right - size.width);
    final width = right - left;
    final arrowX = (_anchor.center.dx - left).clamp(20.0, width - 20.0);
    final theme = Theme.of(context);
    return Stack(
      children: [
        Positioned(
          left: left,
          top: _anchor.bottom,
          width: width,
          child: Material(
            color: theme.colorScheme.surfaceContainerHigh,
            elevation: 8,
            clipBehavior: Clip.antiAlias,
            shape: _ArrowBubbleBorder(arrowX: arrowX),
            child: Padding(
              padding: const EdgeInsets.only(top: _arrowHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: _headerHeight,
                    child: Row(
                      children: [
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '摄像头',
                            style: theme.textTheme.labelMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: '全屏',
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.open_in_full),
                          onPressed: () {
                            widget.onClose();
                            Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) =>
                                    CameraStreamPage(ble: widget.ble),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          tooltip: '关闭',
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close),
                          onPressed: widget.onClose,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: size.height,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ColoredBox(
                            color: Colors.black,
                            child: CameraStreamView(
                              ble: widget.ble,
                              compact: true,
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          bottom: 0,
                          child: _ResizeHandle(
                            onStart: (position) {
                              _dragStartSize = Size(width, size.height);
                              _dragStartPosition = position;
                            },
                            // Measured from the drag start so the corner
                            // follows the finger, including the touch slop.
                            onUpdate: (position) {
                              final start = _dragStartSize!;
                              final moved = position - _dragStartPosition!;
                              setState(() {
                                _size = _savedSize = _clamp(
                                  Size(
                                    start.width - moved.dx,
                                    start.height + moved.dy,
                                  ),
                                  max,
                                );
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Bottom-left corner grip; dragging it resizes the bubble freely.
class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({required this.onStart, required this.onUpdate});

  /// Global finger positions at the start of and during a drag.
  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onUpdate;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '拖动调整大小',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanDown: (details) => onStart(details.globalPosition),
      onPanUpdate: (details) => onUpdate(details.globalPosition),
      child: const SizedBox.square(
        dimension: 36,
        child: CustomPaint(painter: _GripPainter()),
      ),
    ),
  );
}

class _GripPainter extends CustomPainter {
  const _GripPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    // Three diagonal strokes in the bottom-left corner.
    for (final inset in [6.0, 12.0, 18.0]) {
      canvas.drawLine(
        Offset(6, size.height - 6 - inset),
        Offset(6 + inset, size.height - 6),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_GripPainter oldDelegate) => false;
}

/// Rounded rectangle with an upward arrow at [arrowX] on its top edge. The
/// arrow occupies the top [_arrowHeight] of the shape's rect.
class _ArrowBubbleBorder extends ShapeBorder {
  const _ArrowBubbleBorder({required this.arrowX});

  final double arrowX;
  static const _radius = 12.0;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final body = Rect.fromLTRB(
      rect.left,
      rect.top + _arrowHeight,
      rect.right,
      rect.bottom,
    );
    final tip = rect.left + arrowX;
    return Path()
      ..addRRect(RRect.fromRectAndRadius(body, const Radius.circular(_radius)))
      ..moveTo(tip - _arrowWidth / 2, body.top)
      ..lineTo(tip, rect.top)
      ..lineTo(tip + _arrowWidth / 2, body.top)
      ..close();
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}
