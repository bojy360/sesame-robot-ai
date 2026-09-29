import 'dart:math' as math;

/// Moods the shallow brain may pick; each is a firmware face (with a
/// `talk_` variant for while the thought is shown, except `idle`) and a
/// point in pleasure/arousal space that nudges the robot's feelings.
const moodFaces = <String, ({double valence, double arousal, String label})>{
  'happy': (valence: 0.6, arousal: 0.5, label: '开心'),
  'excited': (valence: 0.8, arousal: 0.9, label: '兴奋'),
  'love': (valence: 0.8, arousal: 0.6, label: '喜欢'),
  'surprised': (valence: 0.1, arousal: 0.9, label: '惊讶'),
  'thinking': (valence: 0.0, arousal: 0.4, label: '琢磨'),
  'confused': (valence: -0.1, arousal: 0.5, label: '困惑'),
  'sad': (valence: -0.6, arousal: 0.2, label: '失落'),
  'angry': (valence: -0.6, arousal: 0.8, label: '生气'),
  'sleepy': (valence: 0.0, arousal: 0.05, label: '困'),
  'idle': (valence: 0.1, arousal: 0.3, label: '平静'),
};

/// What the robot wants to do next; the instinct layer will act on these.
const desires = <String>['找主人玩', '撒娇', '探索', '观察', '自娱自乐', '发呆', '休息', '生闷气'];

class MindEvent {
  MindEvent(this.time, this.text);

  final DateTime time;
  final String text;

  Map<String, Object> toJson() => {'t': time.millisecondsSinceEpoch, 'x': text};

  static MindEvent fromJson(Map<String, dynamic> json) => MindEvent(
    DateTime.fromMillisecondsSinceEpoch(json['t'] as int),
    json['x'] as String,
  );
}

/// The robot's inner state: slow drives and a mood that drift with time and
/// react to events. Values are 0–1 except valence (-1–1).
class MindState {
  MindState({
    this.energy = 0.8,
    this.boredom = 0.3,
    this.social = 0.5,
    this.curiosity = 0.5,
    this.valence = 0.2,
    this.arousal = 0.4,
    this.mood = 'idle',
    this.desire = '发呆',
    DateTime? desireSince,
    DateTime? updatedAt,
  }) : desireSince = desireSince ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  double energy;
  double boredom;

  /// Wish for company; rises while alone.
  double social;
  double curiosity;
  double valence;
  double arousal;
  String mood;
  String desire;
  DateTime desireSince;
  DateTime updatedAt;

  /// Advances the drives to [now]. Long absences are simulated too (capped
  /// at a day), so the robot has missed its owner after a night away.
  void advance(DateTime now) {
    var minutes = now.difference(updatedAt).inSeconds / 60;
    updatedAt = now;
    if (minutes <= 0) return;
    minutes = math.min(minutes, 24 * 60);
    final night = now.hour >= 22 || now.hour < 7;
    final resting = desire == '休息';
    energy += minutes * (resting ? 0.02 : (night ? -0.006 : -0.002));
    boredom += minutes * (desire == '自娱自乐' ? -0.02 : 0.012);
    social += minutes * 0.008;
    curiosity += (0.45 - curiosity) * (1 - math.exp(-minutes / 30));
    // Feelings fade back to a mild baseline.
    final fade = 1 - math.exp(-minutes / 8);
    valence += (0.1 - valence) * fade;
    arousal += (0.3 - arousal) * fade;
    _clamp();
  }

  /// Applies an event's effect.
  void feel({
    double energy = 0,
    double boredom = 0,
    double social = 0,
    double curiosity = 0,
    double valence = 0,
    double arousal = 0,
  }) {
    this.energy += energy;
    this.boredom += boredom;
    this.social += social;
    this.curiosity += curiosity;
    this.valence += valence;
    this.arousal += arousal;
    _clamp();
  }

  /// Applies a thought's outcome: the chosen mood pulls the feelings
  /// towards it, and a new desire starts its clock.
  void settle({required String mood, required String desire}) {
    final point = moodFaces[mood];
    if (point != null) {
      this.mood = mood;
      valence += (point.valence - valence) * 0.5;
      arousal += (point.arousal - arousal) * 0.5;
    }
    if (desires.contains(desire) && desire != this.desire) {
      this.desire = desire;
      desireSince = DateTime.now();
    }
    if (desire == '生闷气') valence -= 0.1;
    _clamp();
  }

  void _clamp() {
    energy = energy.clamp(0, 1);
    boredom = boredom.clamp(0, 1);
    social = social.clamp(0, 1);
    curiosity = curiosity.clamp(0, 1);
    valence = valence.clamp(-1, 1);
    arousal = arousal.clamp(0, 1);
  }

  /// Plain-language state for the prompt; words work better than numbers
  /// for a small model.
  String describe() {
    String level(double v, List<String> words) =>
        words[(v * words.length).floor().clamp(0, words.length - 1)];
    final feeling = valence > 0.45
        ? '心情很好'
        : valence > 0.1
        ? '心情不错'
        : valence > -0.2
        ? '心情一般'
        : valence > -0.5
        ? '有点低落'
        : '很不开心';
    final alertness = arousal > 0.7
        ? '很兴奋'
        : arousal > 0.4
        ? '挺精神'
        : '懒洋洋的';
    return [
      '精力：${level(energy, ['快没电了', '很困', '有点累', '还行', '精力充沛'])}',
      '无聊：${level(boredom, ['一点也不无聊', '还好', '有点无聊', '很无聊', '无聊透了'])}',
      '想要陪伴：${level(social, ['不需要', '还好', '有点想主人', '很想主人', '特别想主人'])}',
      '好奇心：${level(curiosity, ['提不起兴趣', '一般', '有点好奇', '很好奇', '好奇得不得了'])}',
      '心情：$feeling，$alertness',
    ].join('\n');
  }

  Map<String, Object> toJson() => {
    'energy': energy,
    'boredom': boredom,
    'social': social,
    'curiosity': curiosity,
    'valence': valence,
    'arousal': arousal,
    'mood': mood,
    'desire': desire,
    'desireSince': desireSince.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static MindState fromJson(Map<String, dynamic> json) {
    double read(String key, double fallback) =>
        (json[key] as num?)?.toDouble() ?? fallback;
    DateTime? time(String key) => json[key] is int
        ? DateTime.fromMillisecondsSinceEpoch(json[key] as int)
        : null;
    return MindState(
      energy: read('energy', 0.8),
      boredom: read('boredom', 0.3),
      social: read('social', 0.5),
      curiosity: read('curiosity', 0.5),
      valence: read('valence', 0.2),
      arousal: read('arousal', 0.4),
      mood: moodFaces.containsKey(json['mood'])
          ? json['mood'] as String
          : 'idle',
      desire: desires.contains(json['desire'])
          ? json['desire'] as String
          : '发呆',
      desireSince: time('desireSince'),
      updatedAt: time('updatedAt'),
    );
  }
}

/// "3 分钟前", "刚刚", "2 小时前".
String ago(DateTime time, DateTime now) {
  final seconds = now.difference(time).inSeconds;
  if (seconds < 45) return '刚刚';
  if (seconds < 3600) return '${(seconds / 60).round()} 分钟前';
  if (seconds < 86400) return '${(seconds / 3600).round()} 小时前';
  return '${(seconds / 86400).round()} 天前';
}

/// Human-readable duration: "3 分钟", "2 小时".
String span(Duration duration) {
  final minutes = duration.inMinutes;
  if (minutes < 1) return '不到 1 分钟';
  if (minutes < 60) return '$minutes 分钟';
  if (minutes < 60 * 24) return '${(minutes / 60).round()} 小时';
  return '${(minutes / 60 / 24).round()} 天';
}
