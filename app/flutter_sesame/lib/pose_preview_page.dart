import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'face_library.dart';
import 'motion_library.dart';
import 'robot_model_view.dart';
import 'robot_pose.dart';

/// Poses the 3D model by firmware joint angles, or plays the firmware's
/// recorded motions on it. Model only: nothing is sent to the robot. Pops
/// with the final angles.
class PosePreviewPage extends StatefulWidget {
  const PosePreviewPage({super.key, required this.initialAngles});

  final Map<String, num> initialAngles;

  @override
  State<PosePreviewPage> createState() => _PosePreviewPageState();
}

class _PosePreviewPageState extends State<PosePreviewPage>
    with SingleTickerProviderStateMixin {
  late Map<String, num> _angles = Map.of(widget.initialAngles);
  late final Ticker _ticker = createTicker(_onTick);
  MotionLibrary? _library;
  Object? _loadError;
  bool _showMotions = true;

  // Playback state.
  MotionTimeline? _playing;
  int _nextServo = 0;
  int _nextFace = 0;
  int _elapsedMs = 0;
  String? _face;

  @override
  void initState() {
    super.initState();
    MotionLibrary.load().then(
      (library) {
        if (mounted) setState(() => _library = library);
      },
      onError: (Object error) {
        if (mounted) setState(() => _loadError = error);
      },
    );
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// Starts [motion] from the current pose; like the firmware, a new motion
  /// replaces the one in progress.
  void _play(MotionTimeline motion) {
    _ticker.stop();
    setState(() {
      _playing = motion;
      _nextServo = 0;
      _nextFace = 0;
      _elapsedMs = 0;
      _face = null;
    });
    _ticker.start();
  }

  void _stop() {
    _ticker.stop();
    setState(() => _playing = null);
  }

  void _onTick(Duration elapsed) {
    final motion = _playing;
    if (motion == null) return;
    final now = elapsed.inMilliseconds;
    Map<String, num>? angles;
    while (_nextServo < motion.servo.length &&
        motion.servo[_nextServo].$1 <= now) {
      final (_, joint, angle) = motion.servo[_nextServo++];
      // A disabled output keeps the model where it is.
      if (angle >= 0) (angles ??= Map.of(_angles))[joint] = angle;
    }
    String? face;
    while (_nextFace < motion.faces.length &&
        motion.faces[_nextFace].$1 <= now) {
      face = motion.faces[_nextFace++].$2;
    }
    final finished = now >= motion.durationMs;
    setState(() {
      if (angles != null) _angles = angles;
      if (face != null) _face = face;
      _elapsedMs = finished ? motion.durationMs : now;
    });
    if (finished) {
      _ticker.stop();
      setState(() => _playing = null);
    }
  }

  void _setAngles(Map<String, num> angles) {
    if (_playing != null) _stop();
    setState(() => _angles = Map.of(angles));
  }

  String get _status {
    final motion = _playing;
    if (motion != null) {
      final face = _face == null ? '' : ' · 表情 ${robotLabel(_face!)}';
      return '模拟中：${robotLabel(motion.name)} '
          '${(_elapsedMs / 1000).toStringAsFixed(1)} / '
          '${(motion.durationMs / 1000).toStringAsFixed(1)} s$face';
    }
    final timing = _library?.timing;
    return timing == null
        ? '仅调整 3D 模型，不会控制机器人。'
        : '仅模拟，不会控制机器人。动作取自固件，时序为固件默认：帧间隔 '
              '${timing['frameDelayMs']} ms，走路 ${timing['walkCycles']} 步，'
              '舵机错开 ${timing['staggerMs']} ms。';
  }

  /// Model only, like the rest of this page.
  Future<void> _pickFace() async {
    final face = await showFacePicker(context, current: _face);
    if (face != null && mounted) setState(() => _face = face);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope<Map<String, num>>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _angles);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('模型姿态', style: TextStyle(fontSize: 15)),
          centerTitle: true,
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: RobotModelView(
                  jointAngles: _angles,
                  face: _face,
                  onScreenTap: _pickFace,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(_status, style: theme.textTheme.bodySmall),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('动作模拟')),
                    ButtonSegment(value: false, label: Text('关节角度')),
                  ],
                  selected: {_showMotions},
                  onSelectionChanged: (selection) =>
                      setState(() => _showMotions = selection.first),
                ),
              ),
              SizedBox(
                height: 300,
                child: _showMotions ? _motionPanel() : _jointPanel(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _motionPanel() {
    final library = _library;
    if (_loadError != null) {
      return Center(child: Text('动作数据加载失败：$_loadError'));
    }
    if (library == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final motion in library.motions.values)
            ChoiceChip(
              label: Text(robotLabel(motion.name)),
              showCheckmark: false,
              selected: _playing?.name == motion.name,
              onSelected: (_) => _play(motion),
            ),
          ActionChip(
            avatar: const Icon(Icons.stop, size: 18),
            label: const Text('停止'),
            onPressed: _playing == null ? null : _stop,
          ),
        ],
      ),
    );
  }

  Widget _jointPanel() => ListView(
    padding: const EdgeInsets.only(top: 4),
    children: [
      for (final joint in robotJoints)
        SizedBox(
          height: 36,
          child: Row(
            children: [
              const SizedBox(width: 16),
              SizedBox(width: 28, child: Text(joint)),
              Expanded(
                child: Slider(
                  value: _angles[joint]!.toDouble(),
                  max: 180,
                  divisions: 180,
                  onChanged: (value) =>
                      _setAngles({..._angles, joint: value.round()}),
                ),
              ),
              SizedBox(width: 44, child: Text('${_angles[joint]!.round()}°')),
            ],
          ),
        ),
    ],
  );
}
