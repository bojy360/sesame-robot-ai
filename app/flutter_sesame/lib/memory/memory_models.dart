/// Things that happen to the robot. Events are the facts: the source for
/// short-term memories and the evidence for long-term ones.
enum EventKind {
  visit('主人来看我'),
  absence('久别重逢'),
  chat('聊天'),
  face('换表情'),
  command('动作指令'),
  poke('戳脑袋'),
  servo('检查关节'),
  body('身体连接'),
  sight('看见'),
  wake('醒来'),
  doodle('画画'),
  misc('其他');

  const EventKind(this.label);
  final String label;

  static EventKind parse(Object? value) => EventKind.values.firstWhere(
    (kind) => kind.name == value,
    orElse: () => EventKind.misc,
  );
}

class MindEvent {
  MindEvent({
    required this.id,
    required this.time,
    required this.kind,
    required this.text,
  });

  final int id;
  final DateTime time;
  final EventKind kind;
  final String text;

  Map<String, Object> toJson() => {
    'id': id,
    't': time.millisecondsSinceEpoch,
    'k': kind.name,
    'x': text,
  };

  static MindEvent fromJson(Map<String, dynamic> json, int fallbackId) =>
      MindEvent(
        id: json['id'] as int? ?? fallbackId,
        time: DateTime.fromMillisecondsSinceEpoch(json['t'] as int),
        kind: EventKind.parse(json['k']),
        text: json['x'] as String,
      );
}

/// One inner-voice thought. Thoughts are the model's own output, so they
/// are never used as evidence for long-term memories.
class Thought {
  Thought({
    required this.time,
    required this.text,
    required this.mood,
    required this.desire,
    this.totalMs,
    this.firstTokenMs,
    this.promptTokens = 0,
    this.completionTokens = 0,
  });

  final DateTime time;
  final String text;
  final String mood;
  final String desire;
  final int? totalMs;
  final int? firstTokenMs;
  final int promptTokens;
  final int completionTokens;

  double get tokensPerSecond {
    final total = totalMs;
    if (total == null || completionTokens <= 1) return 0;
    final decodeMs = total - (firstTokenMs ?? 0);
    return decodeMs <= 0 ? 0 : (completionTokens - 1) / (decodeMs / 1000);
  }

  Map<String, Object> toJson() => {
    't': time.millisecondsSinceEpoch,
    'x': text,
    'm': mood,
    'd': desire,
    'ms': ?totalMs,
    'first': ?firstTokenMs,
    'in': promptTokens,
    'out': completionTokens,
  };

  static Thought fromJson(Map<String, dynamic> json) => Thought(
    time: DateTime.fromMillisecondsSinceEpoch(json['t'] as int),
    text: json['x'] as String,
    mood: json['m'] as String? ?? 'idle',
    desire: json['d'] as String? ?? '发呆',
    totalMs: json['ms'] as int?,
    firstTokenMs: json['first'] as int?,
    promptTokens: json['in'] as int? ?? 0,
    completionTokens: json['out'] as int? ?? 0,
  );
}

/// Where a memory may be used.
const memoryUses = <String, String>{'chat': '对话', 'thought': '念头'};

/// What happened lately, derived by local rules with a start and an expiry.
class ShortTermMemory {
  const ShortTermMemory({
    required this.key,
    required this.category,
    required this.text,
    required this.startsAt,
    required this.expiresAt,
  });

  final String key;
  final String category;
  final String text;
  final DateTime startsAt;
  final DateTime expiresAt;

  bool isActiveAt(DateTime now) =>
      !startsAt.isAfter(now) && expiresAt.isAfter(now);
}

const longTermTypes = <String, String>{
  'habit': '习惯',
  'preference': '喜好',
  'relationship': '关系',
  'fact': '事实',
  'wish': '心愿',
};

/// A pattern across days (e.g. "主人通常晚上来看我"), proposed by DeepSeek
/// and admitted by local evidence rules.
class LongTermMemory {
  LongTermMemory({
    required this.key,
    required this.type,
    required this.title,
    required this.content,
    required this.confidence,
    required this.importance,
    required this.status,
    this.evidence = const [],
    this.counterEvidence = const [],
    this.uses = const ['chat', 'thought'],
    this.userDecision = '',
    DateTime? createdAt,
    DateTime? updatedAt,
    this.validUntil,
    this.recallCount = 0,
    this.lastRecalledAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  final String key;
  final String type;
  final String title;
  final String content;
  final double confidence;
  final int importance;

  /// `active` (admitted), `candidate` (not enough evidence) or `archived`.
  String status;
  final List<String> evidence;
  final List<String> counterEvidence;
  final List<String> uses;

  /// `confirmed`, `incorrect`, `disabled` or empty; kept across analyses.
  String userDecision;
  final DateTime createdAt;
  DateTime updatedAt;
  final DateTime? validUntil;
  int recallCount;
  DateTime? lastRecalledAt;

  /// Whether the memory may shape the robot's thoughts and replies.
  bool usableAt(DateTime now) =>
      status == 'active' &&
      userDecision != 'incorrect' &&
      userDecision != 'disabled' &&
      (validUntil == null || validUntil!.isAfter(now));

  LongTermMemory copyWith({String? status, String? userDecision}) =>
      LongTermMemory(
        key: key,
        type: type,
        title: title,
        content: content,
        confidence: confidence,
        importance: importance,
        status: status ?? this.status,
        evidence: evidence,
        counterEvidence: counterEvidence,
        uses: uses,
        userDecision: userDecision ?? this.userDecision,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
        validUntil: validUntil,
        recallCount: recallCount,
        lastRecalledAt: lastRecalledAt,
      );

  Map<String, Object> toJson() => {
    'key': key,
    'type': type,
    'title': title,
    'content': content,
    'confidence': confidence,
    'importance': importance,
    'status': status,
    'evidence': evidence,
    'counter': counterEvidence,
    'uses': uses,
    'decision': userDecision,
    'created': createdAt.millisecondsSinceEpoch,
    'updated': updatedAt.millisecondsSinceEpoch,
    'validUntil': ?validUntil?.millisecondsSinceEpoch,
    'recalls': recallCount,
    'lastRecalled': ?lastRecalledAt?.millisecondsSinceEpoch,
  };

  static LongTermMemory fromJson(Map<String, dynamic> json) {
    DateTime? time(String key) => json[key] is int
        ? DateTime.fromMillisecondsSinceEpoch(json[key] as int)
        : null;
    List<String> strings(String key) => [
      for (final item in json[key] as List? ?? const []) '$item',
    ];
    return LongTermMemory(
      key: json['key'] as String,
      type: json['type'] as String? ?? 'fact',
      title: json['title'] as String? ?? '',
      content: json['content'] as String? ?? '',
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.5,
      importance: json['importance'] as int? ?? 2,
      status: json['status'] as String? ?? 'candidate',
      evidence: strings('evidence'),
      counterEvidence: strings('counter'),
      uses: json['uses'] == null ? const ['chat', 'thought'] : strings('uses'),
      userDecision: json['decision'] as String? ?? '',
      createdAt: time('created'),
      updatedAt: time('updated'),
      validUntil: time('validUntil'),
      recallCount: json['recalls'] as int? ?? 0,
      lastRecalledAt: time('lastRecalled'),
    );
  }
}

/// A thought seed from DeepSeek: something concrete to wonder about, test
/// or plan, for the shallow brain to take up later.
class Inspiration {
  Inspiration({required this.topic, required this.seed, this.used = false});

  final String topic;
  final String seed;
  bool used;

  Map<String, Object> toJson() => {'topic': topic, 'seed': seed, 'used': used};

  static Inspiration fromJson(Map<String, dynamic> json) => Inspiration(
    topic: json['topic'] as String? ?? '',
    seed: json['seed'] as String? ?? '',
    used: json['used'] == true,
  );
}
