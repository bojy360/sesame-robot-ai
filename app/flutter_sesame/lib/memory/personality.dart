import 'dart:math' as math;

import 'memory_models.dart';

/// The robot's personality: six traits (0–1) shaped by how the owner lives
/// with it. Once a day, the day just ended is settled: what happened that
/// day pushes each trait up or down (at most [dailyLimit]), and traits
/// nothing touched drift back towards where they started. Shown as a radar
/// chart and described to the models.
class Personality {
  Personality([Map<String, double>? values])
    : values = {
        for (final trait in traits)
          trait.key: (values?[trait.key] ?? trait.initial).clamp(0.05, 0.95),
      };

  static const traits = <PersonalityTrait>[
    PersonalityTrait('curious', '好奇', 0.7, [
      '对什么都不太在意',
      '偶尔好奇',
      '挺好奇',
      '很好奇',
      '好奇心爆棚',
    ]),
    PersonalityTrait('clingy', '黏人', 0.55, [
      '很独立',
      '不太黏人',
      '有点黏人',
      '很黏人',
      '离不开主人',
    ]),
    PersonalityTrait('lively', '活泼', 0.6, ['很安静', '偏安静', '挺活泼', '很活泼', '停不下来']),
    PersonalityTrait('naughty', '调皮', 0.45, [
      '很乖',
      '比较乖',
      '有点调皮',
      '很调皮',
      '皮得不行',
    ]),
    PersonalityTrait('proud', '傲娇', 0.35, [
      '很坦率',
      '比较坦率',
      '有点傲娇',
      '很傲娇',
      '傲娇到底',
    ]),
    PersonalityTrait('timid', '胆小', 0.3, [
      '胆子很大',
      '胆子不小',
      '有点胆小',
      '很胆小',
      '一惊一乍',
    ]),
  ];

  static PersonalityTrait trait(String key) =>
      traits.firstWhere((t) => t.key == key);

  /// At most this much change per trait per day, so the personality grows
  /// over weeks rather than flipping in an afternoon.
  static const dailyLimit = 0.04;

  /// Daily pull back towards the starting value for untouched traits.
  static const regression = 0.005;

  /// Settled days kept for the "recent changes" view.
  static const historyDays = 30;

  final Map<String, double> values;

  /// Settled days, oldest first.
  final history = <PersonalityDay>[];

  /// The last day settled (`yyyy-MM-dd`); empty before the first run.
  String lastSettled = '';

  double operator [](String key) => values[key] ?? 0.5;

  /// "很好奇、有点黏人、挺活泼…" for prompts.
  String describe() =>
      [for (final trait in traits) trait.word(this[trait.key])].join('、');

  /// Applies [day]'s changes.
  void apply(PersonalityDay day) {
    for (final MapEntry(:key, :value) in day.deltas.entries) {
      if (values.containsKey(key)) {
        values[key] = (values[key]! + value).clamp(0.05, 0.95);
      }
    }
    history.add(day);
    if (history.length > historyDays) {
      history.removeRange(0, history.length - historyDays);
    }
    lastSettled = day.date;
  }

  /// Change per trait over the last [days] settled days.
  Map<String, double> recentChange({int days = 7}) {
    final recent = history.length > days
        ? history.sublist(history.length - days)
        : history;
    return {
      for (final trait in traits)
        trait.key: recent.fold(
          0.0,
          (sum, d) => sum + (d.deltas[trait.key] ?? 0),
        ),
    };
  }

  Map<String, Object> toJson() => {
    ...values,
    'lastSettled': lastSettled,
    'history': [for (final d in history) d.toJson()],
  };

  static Personality fromJson(Map<String, dynamic>? json) {
    final result = Personality({
      for (final trait in traits)
        if (json?[trait.key] is num)
          trait.key: (json![trait.key] as num).toDouble(),
    });
    result.lastSettled = json?['lastSettled'] as String? ?? '';
    for (final d in json?['history'] as List? ?? const []) {
      if (d is Map<String, dynamic>) {
        result.history.add(PersonalityDay.fromJson(d));
      }
    }
    return result;
  }
}

class PersonalityTrait {
  const PersonalityTrait(this.key, this.label, this.initial, this.words);

  final String key;
  final String label;
  final double initial;
  final List<String> words;

  String word(double value) =>
      words[(value * words.length).floor().clamp(0, words.length - 1)];
}

/// One settled day: how each trait moved and why.
class PersonalityDay {
  const PersonalityDay({
    required this.date,
    required this.deltas,
    required this.reasons,
  });

  final String date;
  final Map<String, double> deltas;

  /// Per trait, the plain-language reasons ("今天互动了 12 次").
  final Map<String, List<String>> reasons;

  Map<String, Object> toJson() => {
    'date': date,
    'deltas': deltas,
    'reasons': reasons,
  };

  static PersonalityDay fromJson(Map<String, dynamic> json) => PersonalityDay(
    date: json['date'] as String? ?? '',
    deltas: {
      for (final e in (json['deltas'] as Map? ?? const {}).entries)
        if (e.value is num) '${e.key}': (e.value as num).toDouble(),
    },
    reasons: {
      for (final e in (json['reasons'] as Map? ?? const {}).entries)
        if (e.value is List)
          '${e.key}': [for (final r in e.value as List) '$r'],
    },
  );
}

String dayKey(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// What happened on one day, counted from events and thoughts.
class DayStats {
  DayStats({
    required this.visits,
    required this.absences,
    required this.chats,
    required this.faces,
    required this.commands,
    required this.pokes,
    required this.checks,
    required this.newKinds,
    required this.kinds,
    required this.happyThoughts,
    required this.sadThoughts,
    required this.surprisedThoughts,
    required this.thoughts,
  });

  /// Counts [day]'s events and thoughts; kinds of event not seen in the
  /// week before count as new.
  factory DayStats.of(
    DateTime day,
    List<MindEvent> events,
    List<Thought> thoughts,
  ) {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    final weekBefore = start.subtract(const Duration(days: 7));
    bool inDay(DateTime t) => !t.isBefore(start) && t.isBefore(end);
    final today = [
      for (final e in events)
        if (inDay(e.time)) e,
    ];
    final seenBefore = {
      for (final e in events)
        if (!e.time.isBefore(weekBefore) && e.time.isBefore(start)) e.kind,
    };
    int count(EventKind kind) => today.where((e) => e.kind == kind).length;
    final dayThoughts = [
      for (final t in thoughts)
        if (inDay(t.time)) t,
    ];
    int moods(Set<String> moods) =>
        dayThoughts.where((t) => moods.contains(t.mood)).length;
    final kinds = {for (final e in today) e.kind}
      ..removeAll({EventKind.wake, EventKind.doodle, EventKind.misc});
    return DayStats(
      visits: count(EventKind.visit) + count(EventKind.absence),
      absences: count(EventKind.absence),
      chats: count(EventKind.chat),
      faces: count(EventKind.face),
      commands: count(EventKind.command),
      pokes: count(EventKind.poke),
      checks: count(EventKind.servo),
      newKinds: kinds.difference(seenBefore).length,
      kinds: kinds.length,
      happyThoughts: moods({'happy', 'excited', 'love'}),
      sadThoughts: moods({'sad', 'angry'}),
      surprisedThoughts: moods({'surprised'}),
      thoughts: dayThoughts.length,
    );
  }

  final int visits;
  final int absences;
  final int chats;
  final int faces;
  final int commands;
  final int pokes;
  final int checks;
  final int newKinds;
  final int kinds;
  final int happyThoughts;
  final int sadThoughts;
  final int surprisedThoughts;
  final int thoughts;

  int get interactions => chats + faces + commands + pokes + checks;
  int get teasing => pokes + faces;
}

/// How [stats] moves each trait, before the daily limit and regression.
/// Every rule can go both ways, so the personality has trade-offs instead
/// of all traits climbing forever.
PersonalityDay settleDay(String date, DayStats s, Personality current) {
  final deltas = <String, double>{};
  final reasons = <String, List<String>>{};
  void push(String trait, double amount, String reason) {
    deltas[trait] = (deltas[trait] ?? 0) + amount;
    (reasons[trait] ??= []).add(reason);
  }

  final unseen = s.visits == 0 && s.interactions == 0;

  // 黏人: company makes it cling; being left alone makes it independent.
  if (s.interactions >= 5 || s.visits >= 3) {
    push(
      'clingy',
      0.015 + 0.002 * math.min(s.interactions, 10),
      '这天陪它互动了 ${s.interactions} 次、来看了 ${s.visits} 次',
    );
  } else if (unseen) {
    push('clingy', -0.02, '一整天没来看它');
  }
  if (s.absences > 0) {
    push('clingy', -0.01 * math.min(s.absences, 2), '离开了很久才回来');
  }

  // 傲娇: neglect makes it huffy; lots of attention melts it.
  if (unseen) {
    push('proud', 0.02, '一整天没人理它');
  } else if (s.absences > 0) {
    push('proud', 0.01 * math.min(s.absences, 3), '久别了 ${s.absences} 次');
  }
  if (s.interactions >= 8) {
    push('proud', -0.02, '被好好陪了一天');
  }

  // 活泼: being moved about; left still, it settles down.
  if (s.commands >= 3) {
    push(
      'lively',
      0.01 + 0.003 * math.min(s.commands, 10),
      '让它动了 ${s.commands} 次',
    );
  } else if (s.commands == 0) {
    push('lively', -0.01, '这天没让它动');
  }
  if (s.thoughts >= 3 && s.happyThoughts * 2 > s.thoughts) {
    push('lively', 0.01, '一天里多半时候心情很好');
  }

  // 调皮: teased (poked, faces changed) it plays along; left alone it
  // becomes well-behaved.
  if (s.teasing >= 3) {
    push(
      'naughty',
      0.01 + 0.003 * math.min(s.teasing, 10),
      '被戳了 ${s.pokes} 次、换了 ${s.faces} 次表情',
    );
  } else if (s.teasing == 0) {
    push('naughty', -0.01, '这天没人逗它');
  }

  // 胆小: familiar company makes it bold; long solitude and frights make
  // it jumpy.
  if (s.interactions >= 5) {
    push('timid', -0.015, '和主人很熟络');
  } else if (unseen) {
    push('timid', 0.01, '一个人待了一天');
  }
  if (s.surprisedThoughts >= 3) {
    push('timid', 0.01, '被吓到了 ${s.surprisedThoughts} 次');
  }

  // 好奇: new things feed it; the same old day dulls it.
  if (s.newKinds > 0) {
    push('curious', 0.01 * math.min(s.newKinds, 3), '遇到了 ${s.newKinds} 种新鲜事');
  }
  if (s.chats >= 3) {
    push('curious', 0.01, '和主人聊了 ${s.chats} 句');
  }
  if (s.newKinds == 0 && s.kinds <= 2) {
    push('curious', -0.01, '这天没什么新鲜的');
  }

  // Daily limit; untouched traits drift back towards where they started.
  final result = <String, double>{};
  for (final trait in Personality.traits) {
    final raw = deltas[trait.key];
    if (raw == null || raw.abs() < 1e-9) {
      final gap = trait.initial - current[trait.key];
      if (gap.abs() > 1e-9) {
        result[trait.key] =
            gap.sign * math.min(gap.abs(), Personality.regression);
        (reasons[trait.key] ??= []).add('没受什么影响，慢慢回到本来的样子');
      }
    } else {
      result[trait.key] = raw.clamp(
        -Personality.dailyLimit,
        Personality.dailyLimit,
      );
    }
  }
  return PersonalityDay(date: date, deltas: result, reasons: reasons);
}
