import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ble/ble_robot_controller.dart';
import 'camera_stream_page.dart';

const _arrowWidth = 16.0;
const _arrowHeight = 8.0;
const _margin = 12.0;

/// Non-modal live camera bubble across the top of the enclosing [Stack]
/// (the area between the app bar and the action drawer), with its arrow at
/// [anchorX], the camera icon's centre in that Stack's coordinates. It
/// spans the full width and never reaches below the Stack, so the controls
/// under it stay usable; only the close button (or fullscreen, which moves
/// the video to its own page) calls [onClose]. The stream stops when the
/// bubble is removed.
class CameraPopover extends StatefulWidget {
  const CameraPopover({
    super.key,
    required this.anchorX,
    required this.ble,
    required this.onClose,
  });

  final double anchorX;
  final BleRobotController ble;
  final VoidCallback onClose;

  @override
  State<CameraPopover> createState() => _CameraPopoverState();
}

class _CameraPopoverState extends State<CameraPopover> {
  static const _headerHeight = 36.0;
  static const _minVideoHeight = 100.0;

  /// Video height; kept for the app session so a resized bubble reopens at
  /// the same height.
  static double? _savedHeight;

  /// Video height and finger position when the current resize drag began.
  double? _dragStartHeight;
  double? _dragStartY;

  /// Keeps the bubble above the drawer even when that leaves less than
  /// [_minVideoHeight], e.g. with the drawer expanded on a short screen.
  double _clamp(double height, double max) {
    final upper = math.max(0.0, max);
    return height.clamp(math.min(_minVideoHeight, upper), upper).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth - 2 * _margin;
          final max =
              constraints.maxHeight - _arrowHeight - _headerHeight - _margin;
          // Default: 4:3 like the OV2640 frames.
          final height = _clamp(_savedHeight ?? width * 3 / 4, max);
          final arrowX = (widget.anchorX - _margin).clamp(20.0, width - 20.0);
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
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
                        height: height,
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
                                  _dragStartHeight = height;
                                  _dragStartY = position.dy;
                                },
                                // Measured from the drag start so the edge
                                // follows the finger, including the touch
                                // slop.
                                onUpdate: (position) => setState(() {
                                  _savedHeight = _clamp(
                                    _dragStartHeight! +
                                        position.dy -
                                        _dragStartY!,
                                    max,
                                  );
                                }),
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
          );
        },
      ),
    );
  }
}

/// Bottom-left corner grip; dragging it up or down resizes the video.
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
