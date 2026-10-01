import 'package:flutter/material.dart';

/// Whether this app is using the robot's camera right now: a live stream
/// (camera popover or page, VR) delivering frames, or the brain's eyes
/// taking photos. Each user reports itself, so the camera icon can show a
/// recording dot while any of them runs.
class CameraActivity extends ValueNotifier<bool> {
  CameraActivity._() : super(false);

  static final shared = CameraActivity._();

  final _users = <Object>{};

  /// Marks [user] as using the camera (or no longer, with `false`).
  void report(Object user, bool active) {
    if (active ? _users.add(user) : _users.remove(user)) {
      value = _users.isNotEmpty;
    }
  }
}

/// Camera icon with a blinking red dot in the middle while the robot's
/// camera is in use ([CameraActivity]).
class CameraLiveIcon extends StatefulWidget {
  const CameraLiveIcon({super.key, this.activity});

  /// Defaults to [CameraActivity.shared]; tests pass their own.
  final ValueNotifier<bool>? activity;

  @override
  State<CameraLiveIcon> createState() => _CameraLiveIconState();
}

class _CameraLiveIconState extends State<CameraLiveIcon>
    with SingleTickerProviderStateMixin {
  late final _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  ValueNotifier<bool> get _activity => widget.activity ?? CameraActivity.shared;

  @override
  void initState() {
    super.initState();
    _activity.addListener(_update);
    _update();
  }

  @override
  void didUpdateWidget(CameraLiveIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activity != widget.activity) {
      (oldWidget.activity ?? CameraActivity.shared).removeListener(_update);
      _activity.addListener(_update);
      _update();
    }
  }

  @override
  void dispose() {
    _activity.removeListener(_update);
    _blink.dispose();
    super.dispose();
  }

  /// Blinks only while active, so an idle icon schedules no frames.
  void _update() {
    if (_activity.value) {
      if (!_blink.isAnimating) _blink.repeat(reverse: true);
    } else {
      _blink
        ..stop()
        ..value = 0;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      const Icon(Icons.videocam_outlined),
      if (_activity.value)
        // The camera body's centre, left of the lens wedge.
        Positioned.fill(
          child: Align(
            alignment: const Alignment(-0.16, 0),
            child: FadeTransition(
              opacity: Tween(begin: 1.0, end: 0.15).animate(_blink),
              child: const SizedBox.square(
                key: Key('camera-live-dot'),
                dimension: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFFE53935),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
