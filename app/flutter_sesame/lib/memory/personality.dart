/// The robot's personality: six traits (0–1) that drift slowly with what it
/// lives through, shown as a radar chart and described to the models.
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

  /// At most this much change per trait per day, so the personality grows
  /// over weeks rather than flipping in an afternoon.
  static const dailyLimit = 0.04;

  final Map<String, double> values;

  /// Today's change so far, per trait (reset each day).
  final Map<String, double> _today = {};
  String _day = '';

  double operator [](String key) => values[key] ?? 0.5;

  /// Nudges traits by [deltas], within today's limit.
  void nudge(Map<String, double> deltas, DateTime now) {
    final day = '${now.year}-${now.month}-${now.day}';
    if (day != _day) {
      _day = day;
      _today.clear();
    }
    for (final MapEntry(:key, :value) in deltas.entries) {
      if (!values.containsKey(key)) continue;
      final used = _today[key] ?? 0;
      final allowed = (used + value).clamp(-dailyLimit, dailyLimit) - used;
      if (allowed == 0) continue;
      _today[key] = used + allowed;
      values[key] = (values[key]! + allowed).clamp(0.05, 0.95);
    }
  }

  /// "很好奇、有点黏人、挺活泼…" for prompts.
  String describe() =>
      [for (final trait in traits) trait.word(this[trait.key])].join('、');

  Map<String, Object> toJson() => {...values, '_day': _day, '_today': _today};

  static Personality fromJson(Map<String, dynamic>? json) {
    final result = Personality({
      for (final trait in traits)
        if (json?[trait.key] is num)
          trait.key: (json![trait.key] as num).toDouble(),
    });
    result._day = json?['_day'] as String? ?? '';
    final today = json?['_today'];
    if (today is Map) {
      for (final entry in today.entries) {
        if (entry.value is num) {
          result._today['${entry.key}'] = (entry.value as num).toDouble();
        }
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
