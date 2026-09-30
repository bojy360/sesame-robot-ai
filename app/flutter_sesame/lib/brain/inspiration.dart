import 'dart:convert';

import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';
import '../memory/mind_store.dart';
import 'persona.dart';

/// Asks DeepSeek (the deep brain) for a batch of thought seeds, built from
/// the robot's personality, memories and recent days, so the small
/// on-device model has fresh, specific things to think about instead of
/// circling the same few events.
///
/// Automatic and budgeted: runs only when fewer than [lowWater] seeds are
/// left, at most every [interval], and within the DeepSeek budget.
class InspirationService {
  InspirationService({
    MindStore? store,
    DeepSeekBudget? budget,
    DeepSeekService? service,
    DeepSeekKeyStore? keys,
  }) : _store = store ?? MindStore.shared,
       _budget = budget ?? DeepSeekBudget.shared,
       _service = service ?? DeepSeekService(),
       _keys = keys ?? DeepSeekKeyStore();

  static const lowWater = 3;
  static const interval = Duration(hours: 3);

  final MindStore _store;
  final DeepSeekBudget _budget;
  final DeepSeekService _service;
  final DeepSeekKeyStore _keys;
  bool _running = false;
  DateTime? _lastBlockedAt;

  Future<void> maybeRefill() async {
    if (_running || _store.unusedInspirations.length >= lowWater) return;
    final last = _store.lastInspirationAt;
    final now = DateTime.now();
    if (last != null && now.difference(last) < interval) return;
    if (!await _budget.isEnabled()) return;
    final apiKey = await _keys.read();
    if (apiKey == null) return;
    const trigger = '浅脑的灵感快用完了';
    final blocked = await _budget.blockReason();
    if (blocked != null) {
      final lastBlocked = _lastBlockedAt;
      if (lastBlocked == null ||
          now.difference(lastBlocked) > const Duration(hours: 1)) {
        _lastBlockedAt = now;
        await _budget.record(
          kind: 'deep_inspire',
          status: 'blocked',
          trigger: trigger,
          result: blocked,
        );
      }
      return;
    }
    _running = true;
    final clock = Stopwatch()..start();
    try {
      final reply = await _service.complete(
        apiKey: apiKey,
        json: true,
        temperature: 1.0,
        messages: [
          {'role': 'system', 'content': _systemPrompt},
          {'role': 'user', 'content': _context(now)},
        ],
      );
      final decoded = jsonDecode(reply.content);
      final seeds = [
        if (decoded is Map && decoded['seeds'] is List)
          for (final raw in decoded['seeds'] as List)
            if (raw is Map && '${raw['seed'] ?? ''}'.trim().isNotEmpty)
              Inspiration(
                topic: '${raw['topic'] ?? ''}'.trim(),
                seed: '${raw['seed']}'.trim(),
              ),
      ];
      if (seeds.isEmpty) throw const FormatException('没有得到灵感');
      _store.addInspirations(seeds.take(12).toList(), now);
      await _budget.record(
        kind: 'deep_inspire',
        status: 'ok',
        trigger: trigger,
        result: seeds.map((s) => s.seed).take(4).join('；'),
        promptTokens: reply.promptTokens,
        completionTokens: reply.completionTokens,
        durationMs: clock.elapsedMilliseconds,
      );
    } catch (e) {
      // Wait the full interval before trying again.
      _store.lastInspirationAt = now;
      await _budget.record(
        kind: 'deep_inspire',
        status: 'failed',
        trigger: trigger,
        result: DeepSeekService.describeError(e),
        durationMs: clock.elapsedMilliseconds,
      );
    } finally {
      _running = false;
    }
  }

  String _context(DateTime now) {
    final recent = _store.events.length > 30
        ? _store.events.sublist(_store.events.length - 30)
        : _store.events;
    final thoughts = _store.thoughts.length > 8
        ? _store.thoughts.sublist(_store.thoughts.length - 8)
        : _store.thoughts;
    return [
      '现在：${now.month}月${now.day}日 ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
      '性格：${_store.personality.describe()}',
      if (_store.activeConcern(now) case final concern?) '正惦记的事：$concern',
      _store.memoryContext(use: 'thought'),
      '最近发生的事：',
      for (final e in recent) '- ${describeAgo(e.time)}：${e.text}',
      '最近的念头（已经想过，灵感要避开这些）：',
      for (final t in thoughts) '- ${t.text}',
    ].join('\n');
  }

  static const _systemPrompt =
      '$robotPersona\n'
      '你是小蛛的“深层大脑”。小蛛平时靠一个很小的本地模型产生念头，它容易想来想去都是同一件事。'
      '请根据小蛛的性格、记忆和最近发生的事，给它写 10 条“灵感”：每条是一个具体的、能引发思考的素材，'
      '比如一个可以观察或推理的问题、一个关于主人习惯的假设、一个可以做的小实验或小计划、一次对自己身体的检查、'
      '一件值得回想的往事、一个机器人式的冷知识或脑洞。\n'
      '要求：彼此话题不同；具体、有细节、好玩，像一个有性格的小玩具会想的事，不要像数据分析；'
      '只基于给出的信息和常识，不编造没发生的事；'
      '每条 seed 不超过 30 个字；topic 用 2～4 个字概括。\n'
      '只返回 JSON：{"seeds":[{"topic":"推理","seed":"主人最近总在晚上打开 App，是不是白天在上班？"}]}';
}
