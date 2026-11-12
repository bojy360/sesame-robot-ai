import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';
import '../ble/sesame_ble_protocol.dart';
import '../data/app_database.dart';
import '../motion_library.dart';
import '../robot_pose.dart';
import 'mind_state.dart';
import 'shallow_brain.dart';

/// Motions that fit each mood; `idle` has none.
const moodMotions = <String, List<String>>{
  'happy': ['wave', 'cute'],
  'excited': ['dance', 'swim', 'crab'],
  'love': ['cute', 'bow'],
  'surprised': ['shake', 'freaky'],
  'thinking': ['point'],
  'confused': ['shrug'],
  'sad': ['shrug', 'dead'],
  'angry': ['pushup', 'shake'],
  'sleepy': ['rest'],
};

/// The motion a thought's [mood] moves the robot to, or null to stay still.
/// A new mood always shows; the same mood again only sometimes, more often
/// when aroused.
String? motionForMood(
  String mood, {
  required bool moodChanged,
  required double arousal,
  math.Random? random,
}) {
  final options = moodMotions[mood];
  if (options == null) return null;
  final rng = random ?? math.Random();
  if (!moodChanged && rng.nextDouble() > 0.25 + arousal * 0.5) return null;
  return options[rng.nextInt(options.length)];
}

/// The shallow brain's own motions (设置 › 动作 › 浅脑控制动作): after a
/// thought, the mood can move the robot with a matching face.
///
/// It never fights anyone for the body. One motion waits at a time (a newer
/// one replaces it, the same one is not queued twice) until:
/// - no motion from anyone else (buttons, gestures, games, notices, servo
///   tests) was sent for [ownerQuiet];
/// - its own previous motion has ended, plus [gap];
/// - the robot's screen is not showing a picture (until the home page's
///   picture bubble is closed);
/// - the robot reports no motion running (`status`), which also covers
///   the H5 page.
/// A wish that waited longer than [expiry] is dropped. Which motion to do,
/// even the same one again, is the brain's call. Each outcome is logged as
/// a run.
class BrainMotion extends ChangeNotifier {
  BrainMotion({
    required this.ble,
    required this.brain,
    AppDatabase? db,
    math.Random? random,
    DateTime Function()? clock,
    this.poll = const Duration(seconds: 1),
  }) : _db = db ?? AppDatabase.shared,
       _random = random ?? math.Random(),
       _clock = clock ?? DateTime.now;

  final BleRobotController ble;
  final ShallowBrain brain;
  final AppDatabase _db;
  final math.Random _random;
  final DateTime Function() _clock;

  /// How often a waiting motion checks whether the body is free.
  final Duration poll;

  static const settingKey = 'brain_motions';
  static const ownerQuiet = Duration(seconds: 20);
  static const gap = Duration(seconds: 20);
  static const expiry = Duration(minutes: 1);

  /// Firmware default when the motion library has no timeline for it.
  static const _defaultDurationMs = 4000;

  bool enabled = false;

  /// The motion waiting for the body to be free.
  ({String motion, String? face, String trigger, DateTime at})? pending;

  /// The motion the robot is doing on its own right now.
  String? running;

  DateTime? _runningUntil;
  Map<String, int> _durations = const {};
  bool _pumping = false;
  bool _disposed = false;

  Future<void> init() async {
    enabled = await _db.setting(settingKey) == '1';
    brain.onSettle = _onSettle;
    brain.addListener(_onBrain);
    ble.addListener(_onBle);
    try {
      final library = await MotionLibrary.load();
      _durations = {
        for (final m in library.motions.values) m.name: m.durationMs,
      };
    } catch (_) {
      // Keep the default duration.
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    if (!value) _drop();
    await _db.setSetting(settingKey, value ? '1' : '0');
    notifyListeners();
  }

  /// What it is doing, for the switch's subtitle.
  String? get status {
    if (running case final motion?) return '正在${robotLabel(motion)}';
    if (pending case final wish?) return '等待${robotLabel(wish.motion)}';
    return null;
  }

  bool get _active => enabled && brain.enabled && ble.connected;

  void _onBrain() {
    if (!brain.enabled) _drop();
  }

  void _onBle() {
    if (!ble.connected) _drop();
  }

  void _onSettle(String mood, String desire, {required bool moodChanged}) {
    if (!_active) return;
    final motion = motionForMood(
      mood,
      moodChanged: moodChanged,
      arousal: brain.state.arousal,
      random: _random,
    );
    if (motion == null) return;
    request(
      motion,
      face: mood,
      trigger: '${moodFaces[mood]?.label ?? mood}｜想$desire',
    );
  }

  /// Wants to do [motion] (with [face] meanwhile) once the body is free.
  /// Returns false when it is ignored: switched off, the same motion is
  /// already waiting or running.
  bool request(String motion, {String? face, String trigger = ''}) {
    if (!_active) return false;
    final now = _clock();
    if (running == motion || pending?.motion == motion) return false;
    pending = (motion: motion, face: face, trigger: trigger, at: now);
    notifyListeners();
    unawaited(_pump());
    return true;
  }

  /// Why the body is not free now (null when it is), apart from the robot
  /// itself.
  String? _localBusy(DateTime now) {
    final owner = ble.lastMotionAt;
    if (owner != null && now.difference(owner) < ownerQuiet) return '主人在操作';
    if (ble.battery.value?.level == BatteryLevel.critical) return '电量过低';
    // A motion's face would cover the picture on the robot's screen.
    if (brain.showsDoodle && ble.supportsCanvas) return '屏幕在显示画';
    final until = _runningUntil;
    if (until != null && now.isBefore(until.add(gap))) return '刚动过';
    return null;
  }

  Future<bool> _robotIdle() async {
    try {
      final current = (await ble.status())['currentCommand'];
      return current == null || current == 'stop';
    } catch (_) {
      return false;
    }
  }

  /// Waits until the body is free, then does the waiting motion. Only one
  /// runs at a time.
  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (!_disposed) {
        final wish = pending;
        if (wish == null || !_active) break;
        var now = _clock();
        if (now.difference(wish.at) > expiry) {
          pending = null;
          notifyListeners();
          await _log(wish.motion, wish.trigger, 'expired', '等太久，算了', wish.at);
          continue;
        }
        if (_localBusy(now) == null && await _robotIdle()) {
          // Re-check: the owner may have pressed something meanwhile.
          now = _clock();
          if (pending == wish && _active && _localBusy(now) == null) {
            await _perform(wish);
            continue;
          }
        }
        await Future<void>.delayed(poll);
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _perform(
    ({String motion, String? face, String trigger, DateTime at}) wish,
  ) async {
    final now = _clock();
    pending = null;
    running = wish.motion;
    final duration = Duration(
      milliseconds: _durations[wish.motion] ?? _defaultDurationMs,
    );
    _runningUntil = now.add(duration);
    notifyListeners();
    final waited = now.difference(wish.at).inSeconds;
    try {
      await ble.control(command: wish.motion, face: wish.face, own: true);
      await _log(
        wish.motion,
        wish.trigger,
        'ok',
        waited > 0
            ? '${robotLabel(wish.motion)}（等了 $waited 秒）'
            : robotLabel(wish.motion),
        wish.at,
      );
    } catch (e) {
      _runningUntil = null;
      await _log(wish.motion, wish.trigger, 'failed', '$e', wish.at);
    }
    while (!_disposed && _clock().isBefore(_runningUntil ?? now)) {
      await Future<void>.delayed(poll);
    }
    running = null;
    if (!_disposed) notifyListeners();
  }

  void _drop() {
    if (pending == null) return;
    pending = null;
    notifyListeners();
  }

  Future<void> _log(
    String motion,
    String trigger,
    String status,
    String result,
    DateTime since,
  ) async {
    try {
      await _db.insertRun(
        BrainRun(
          time: since,
          kind: 'motion',
          status: status,
          trigger: trigger,
          result: result,
          durationMs: _clock().difference(since).inMilliseconds,
        ),
      );
    } catch (_) {
      // The log is only for the owner's curiosity.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (brain.onSettle == _onSettle) brain.onSettle = null;
    brain.removeListener(_onBrain);
    ble.removeListener(_onBle);
    super.dispose();
  }
}
