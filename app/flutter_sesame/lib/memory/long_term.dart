import 'dart:convert';

import '../cloud/deepseek.dart';
import 'memory_models.dart';

/// Bump when the analysis prompt or admission rules change, so memories
/// are re-analysed once even if no new events arrived.
const longTermSchemaVersion = 1;

/// Confidence from the evidence alone (same rule as flutter_fit): the
/// model's own certainty is not trusted.
double memoryConfidence({
  required int support,
  required int dates,
  required int counter,
}) =>
    (0.35 +
            support.clamp(0, 5) * 0.10 +
            dates.clamp(0, 3) * 0.08 -
            counter.clamp(0, 3) * 0.15)
        .clamp(0.2, 0.95);

/// Asks DeepSeek for patterns across days of events, then admits them by
/// local rules:
///
/// - every piece of evidence must name an event that really exists;
/// - `active` needs ≥ 3 distinct events on ≥ 2 dates, no counter-evidence,
///   and at least one event that is not something the owner merely said;
/// - anything else stays a `candidate` and is not used.
class LongTermAnalyzer {
  LongTermAnalyzer({DeepSeekService? service})
    : _service = service ?? DeepSeekService();

  final DeepSeekService _service;

  Future<
    ({List<LongTermMemory> memories, int promptTokens, int completionTokens})
  >
  analyze({
    required String apiKey,
    required List<MindEvent> events,
    required List<LongTermMemory> existing,
    required String personality,
  }) async {
    final byId = {for (final e in events) e.id: e};
    final reply = await _service.complete(
      apiKey: apiKey,
      json: true,
      messages: [
        {'role': 'system', 'content': _systemPrompt},
        {
          'role': 'user',
          'content': jsonEncode({
            'robot_personality': personality,
            'events': [
              for (final e in events)
                {
                  'id': e.id,
                  'time': _stamp(e.time),
                  'kind': e.kind.label,
                  'text': e.text,
                },
            ],
            'existing_memories': [
              for (final m in existing)
                {
                  'memory_key': m.key,
                  'title': m.title,
                  'status': m.status,
                  'user_decision': m.userDecision,
                },
            ],
          }),
        },
      ],
    );
    final decoded = jsonDecode(_stripFence(reply.content));
    if (decoded is! Map || decoded['memories'] is! List) {
      throw const FormatException('长期记忆分析格式不正确');
    }
    return (
      memories: [
        for (final raw in (decoded['memories'] as List).take(12))
          if (raw is Map<String, dynamic>) ?_admit(raw, byId),
      ],
      promptTokens: reply.promptTokens,
      completionTokens: reply.completionTokens,
    );
  }

  LongTermMemory? _admit(Map<String, dynamic> json, Map<int, MindEvent> byId) {
    final title = '${json['title'] ?? ''}'.trim();
    final content = '${json['content'] ?? ''}'.trim();
    if (title.isEmpty || content.isEmpty) return null;
    final type = longTermTypes.containsKey(json['type'])
        ? json['type'] as String
        : 'fact';

    List<MindEvent> cited(Object? list) {
      final seen = <int>{};
      return [
        for (final item in list is List ? list : const [])
          for (final match in RegExp(r'#(\d+)').allMatches('$item'))
            if (byId[int.parse(match.group(1)!)] case final event?)
              if (seen.add(event.id)) event,
      ];
    }

    final support = cited(json['evidence']);
    final counter = cited(json['counter_evidence']);
    if (support.isEmpty) return null;
    final dates = {for (final e in support) _day(e.time)}.length;
    final objective = support.any((e) => e.kind != EventKind.chat);
    final reliable =
        support.length >= 3 && dates >= 2 && counter.isEmpty && objective;
    final uses = [
      for (final use
          in json['allowed_uses'] is List
              ? json['allowed_uses'] as List
              : const [])
        if (memoryUses.containsKey(use)) '$use',
    ];
    return LongTermMemory(
      key: _key(json['memory_key'], type, title),
      type: type,
      title: title,
      content: content,
      confidence: memoryConfidence(
        support: support.length,
        dates: dates,
        counter: counter.length,
      ),
      importance: ((json['importance'] as num?)?.round() ?? 2).clamp(1, 3),
      status: reliable ? 'active' : 'candidate',
      evidence: [
        for (final e in support) '${_stamp(e.time)} 事件#${e.id}：${e.text}',
      ],
      counterEvidence: [
        for (final e in counter) '${_stamp(e.time)} 事件#${e.id}：${e.text}',
      ],
      uses: uses.isEmpty ? const ['chat', 'thought'] : uses,
      validUntil: DateTime.tryParse('${json['valid_until'] ?? ''}'),
    );
  }

  /// Upserts [fresh] into [existing] by key, keeping user decisions and
  /// recall stats; old AI memories not returned again (and never decided
  /// on by the user) are archived.
  static List<LongTermMemory> merge(
    List<LongTermMemory> existing,
    List<LongTermMemory> fresh,
  ) {
    final byKey = {for (final m in existing) m.key: m};
    final result = <String, LongTermMemory>{};
    for (final m in fresh) {
      final old = byKey[m.key];
      if (old != null) {
        m
          ..userDecision = old.userDecision
          ..recallCount = old.recallCount
          ..lastRecalledAt = old.lastRecalledAt;
      }
      result[m.key] = LongTermMemory(
        key: m.key,
        type: m.type,
        title: m.title,
        content: m.content,
        confidence: m.confidence,
        importance: m.importance,
        status: m.status,
        evidence: m.evidence,
        counterEvidence: m.counterEvidence,
        uses: m.uses,
        userDecision: m.userDecision,
        createdAt: old?.createdAt,
        validUntil: m.validUntil,
        recallCount: m.recallCount,
        lastRecalledAt: m.lastRecalledAt,
      );
    }
    for (final old in existing) {
      if (result.containsKey(old.key)) continue;
      result[old.key] = old.userDecision.isEmpty && old.status != 'archived'
          ? old.copyWith(status: 'archived')
          : old;
    }
    return result.values.toList();
  }

  static String _day(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  static String _stamp(DateTime t) =>
      '${_day(t)} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _key(Object? value, String type, String title) {
    final candidate = '${value ?? ''}'.trim().toLowerCase();
    if (RegExp(r'^[a-z0-9]+(?:[._:-][a-z0-9]+)*$').hasMatch(candidate)) {
      return candidate;
    }
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(title.toLowerCase())) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0x7FFFFFFFFFFFFFFF;
    }
    return '$type:${hash.toRadixString(16)}';
  }

  static String _stripFence(String value) => value
      .trim()
      .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
      .replaceFirst(RegExp(r'\s*```$'), '');

  static const _systemPrompt = '''
你是桌面小机器人「小蛛」的记忆整理助手。输入是小蛛在主人手机上记录的事件（每条有 id、时间、类型和描述），以及已有的长期记忆。
请找出跨越多天、稳定的规律，作为小蛛的长期记忆，比如主人通常什么时间来看它、主人喜欢让它做什么动作、主人常聊什么话题、主人和它互动的方式等。
只返回 JSON：{"memories":[{"memory_key":"稳定的英文语义键，如 habit:owner:evening_visit","type":"habit|preference|relationship|fact|wish","title":"简短结论（小蛛视角，如：主人常在晚上来看我）","content":"一两句说明，以及小蛛可以怎么做","importance":1,"evidence":["YYYY-MM-DD HH:mm 事件#id：摘要"],"counter_evidence":[],"allowed_uses":["chat","thought"],"valid_until":null}]}
规则：
1. 只根据输入的事件推断，不补充不存在的事实；每条证据必须写出真实存在的事件 #id。
2. 单次事件不能形成规律。规律至少需要三个不同事件、覆盖至少两个不同日期；证据不足的结论不要返回。
3. 主动查找反例写入 counter_evidence。
4. 「聊天」类事件是主人说的话，只能作为偏好或话题线索；仅由聊天支持的结论不可靠。
5. existing_memories 中语义相同的结论必须复用原 memory_key；user_decision 为 incorrect 的结论不要再生成，disabled 的结论不要用于 allowed_uses。
6. importance：1 普通，2 重要，3 很重要。allowed_uses：chat 表示聊天时可用，thought 表示小蛛产生念头时可用。
7. 最多返回 12 条最重要、互不重复的记忆；没有可靠规律时返回空数组。''';
}
