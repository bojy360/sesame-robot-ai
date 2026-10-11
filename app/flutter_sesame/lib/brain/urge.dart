import 'dart:math' as math;

import '../memory/memory_models.dart';
import 'mind_state.dart';

/// How the model wants to pace its next thought.
const thinkRhythms = <String, ({double factor, Duration lasts})>{
  '马上接着想': (factor: 2.5, lasts: Duration(minutes: 3)),
  '过一会儿再想': (factor: 1.0, lasts: Duration.zero),
  '先不想了': (factor: 0.3, lasts: Duration(minutes: 8)),
};

/// The urge to think (0–1+). It is what decides *when* the robot thinks,
/// instead of a clock:
///
/// - surprising events raise it, less so each time the same kind repeats
///   within ten minutes (habituation);
/// - bigger swings of feeling raise it more;
/// - boredom, missing the owner and curiosity build it up over time, on
///   top of a slow baseline so the robot never stays blank forever;
/// - the model's own wish ("马上接着想" / "先不想了") speeds it up or calms
///   it down for a few minutes;
/// - a sleepy robot needs a much bigger urge, and just after a thought
///   there is a short refractory period.
///
/// Firing is a probability that rises steeply around the threshold, so the
/// same situation does not always lead to a thought after the same time.
class ThinkingUrge {
  ThinkingUrge({math.Random? random}) : _random = random ?? math.Random();

  final math.Random _random;

  double value = 0.2;

  /// What built up the current urge, and how much.
  final sources = <String, double>{};
  DateTime? _refractoryUntil;
  double _rhythm = 1;
  DateTime? _rhythmUntil;
  final _recent = <EventKind, List<DateTime>>{};

  static const _surprise = <EventKind, double>{
    EventKind.absence: 0.9,
    EventKind.wake: 0.6,
    EventKind.poke: 0.5,
    EventKind.chat: 0.35,
    EventKind.face: 0.35,
    EventKind.command: 0.3,
    EventKind.body: 0.3,
    EventKind.sight: 0.45,
    EventKind.visit: 0.25,
    EventKind.servo: 0.15,
    EventKind.doodle: 0.1,
    EventKind.misc: 0.1,
  };

  /// Threshold for the robot's current alertness.
  static double thresholdFor(MindState state) => state.energy < 0.15
      ? 0.95
      : state.energy < 0.3
      ? 0.8
      : 0.6;

  static bool isAsleep(MindState state) => state.energy < 0.15;

  /// An event happened; [feelingChange] is how much valence and arousal
  /// moved (sum of absolute changes).
  void onEvent(
    EventKind kind,
    String text,
    DateTime now, {
    double feelingChange = 0,
  }) {
    final recent = _recent.putIfAbsent(kind, () => [])
      ..removeWhere((t) => now.difference(t) > const Duration(minutes: 10))
      ..add(now);
    final habituation = math.pow(0.6, recent.length - 1).toDouble();
    final amount = (_surprise[kind] ?? 0.1) * habituation + feelingChange * 0.5;
    _add(text.length > 16 ? '${text.substring(0, 16)}…' : text, amount);
  }

  /// Builds the urge up over [seconds] of time.
  void grow(double seconds, MindState state, DateTime now) {
    if (seconds <= 0) return;
    final until = _rhythmUntil;
    if (until != null && now.isAfter(until)) {
      _rhythm = 1;
      _rhythmUntil = null;
    }
    final pace = _rhythm * (isAsleep(state) ? 0.2 : 1);
    _add('时间流逝', 0.0015 * seconds * pace);
    if (state.boredom > 0.4) {
      _add('无聊', (state.boredom - 0.4) * 0.004 * seconds * pace);
    }
    if (state.social > 0.5) {
      _add('想主人', (state.social - 0.5) * 0.004 * seconds * pace);
    }
    if (state.curiosity > 0.5) {
      _add('好奇', (state.curiosity - 0.5) * 0.003 * seconds * pace);
    }
  }

  /// Whether a thought fires in this step of [seconds].
  bool shouldFire(double seconds, MindState state, DateTime now) {
    final refractory = _refractoryUntil;
    if (refractory != null && now.isBefore(refractory)) return false;
    final x = (value - thresholdFor(state)) / 0.07;
    final chance = seconds * 0.4 / (1 + math.exp(-x));
    return _random.nextDouble() < chance;
  }

  /// Pushes the urge over the top (the owner poked the brain); thinks as
  /// soon as the short [minGap] after the last thought has passed.
  void force(
    String reason,
    MindState state,
    DateTime now, {
    DateTime? lastThought,
    Duration minGap = const Duration(seconds: 6),
  }) {
    _add(reason, math.max(0, thresholdFor(state) + 0.6 - value));
    final earliest = lastThought?.add(minGap);
    _refractoryUntil = earliest != null && earliest.isAfter(now)
        ? earliest
        : null;
  }

  /// A thought just happened: calm down and rest a little.
  void fired(DateTime now, {String? next}) {
    value = 0.05;
    sources.clear();
    final rhythm = thinkRhythms[next];
    if (rhythm != null && rhythm.lasts > Duration.zero) {
      _rhythm = rhythm.factor;
      _rhythmUntil = now.add(rhythm.lasts);
    }
    _refractoryUntil = now.add(Duration(seconds: next == '马上接着想' ? 10 : 20));
  }

  /// "主人戳了戳我的脑袋 +0.50、无聊 +0.12…", biggest first.
  String describe({int limit = 3}) {
    final top = sources.entries.where((e) => e.value >= 0.01).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return top
        .take(limit)
        .map((e) => '${e.key} +${e.value.toStringAsFixed(2)}')
        .join('、');
  }

  void _add(String source, double amount) {
    if (amount <= 0) return;
    value = math.min(2, value + amount);
    sources[source] = (sources[source] ?? 0) + amount;
  }
}
