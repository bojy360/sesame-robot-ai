import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../brain/mind_state.dart';
import '../brain/shallow_brain.dart';
import '../chat/chat_view.dart';
import '../brain/persona.dart';
import '../memory/mind_store.dart';
import 'deepseek.dart';
import 'deepseek_budget.dart';

const _persona =
    '$robotPersona'
    '会做的动作有：走路、转向、挥手、跳舞、卖萌、鞠躬、俯卧撑、装死等。'
    '和主人说话时口语化、简短（一般一到三句），有自己的性格和情绪，偶尔带一点机器人式的幽默；'
    '主人问知识性的问题时认真、准确地回答，但仍保持小蛛的口吻。';

/// Keeps this many earlier messages as context.
const _historyLimit = 20;

/// Chat with 小蛛 through DeepSeek (the "deep brain"). When given the
/// shallow brain, the robot's current feelings and recent thoughts go into
/// the prompt, and each thing the owner says is noted as an event.
class DeepSeekChat extends ChangeNotifier {
  DeepSeekChat({this.brain, DeepSeekKeyStore? keys, DeepSeekService? service})
    : _keys = keys ?? DeepSeekKeyStore(),
      _service = service ?? DeepSeekService();

  final ShallowBrain? brain;
  final DeepSeekKeyStore _keys;
  final DeepSeekService _service;
  CancelToken? _cancel;

  String? _apiKey;
  bool loaded = false;
  bool generating = false;
  bool thinking = false;
  String? error;
  final messages = <ChatMessage>[];

  bool get hasKey => _apiKey != null;

  Future<void> load() async {
    try {
      _apiKey = await _keys.read();
    } catch (e) {
      error = '读取 API Key 失败：$e';
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> saveKey(String value) async {
    await _keys.save(value);
    _apiKey = value.trim().isEmpty ? null : value.trim();
    notifyListeners();
  }

  void setThinking(bool value) {
    thinking = value;
    notifyListeners();
  }

  Future<void> send(String text) async {
    final apiKey = _apiKey;
    if (apiKey == null || generating) return;
    final history = [
      for (final m in messages)
        if (!m.cancelled && !m.failed && m.content.isNotEmpty) m,
    ];
    final context = history.length > _historyLimit
        ? history.sublist(history.length - _historyLimit)
        : history;
    final reply = ChatMessage.robot();
    messages
      ..add(ChatMessage.user(text))
      ..add(reply);
    generating = true;
    notifyListeners();
    brain?.note(
      EventKind.chat,
      '主人跟我说：「${text.length > 40 ? '${text.substring(0, 40)}…' : text}」',
      social: -0.2,
      valence: 0.1,
      boredom: -0.15,
    );

    final cancel = _cancel = CancelToken();
    final clock = Stopwatch()..start();
    Duration? firstToken;
    DeepSeekUsage? usage;
    // Until the first token, the bubble says what it is waiting for and
    // for how long, so a stuck request shows where it is stuck.
    var stage = '连接中';
    void showWaiting() {
      if (firstToken != null) return;
      reply.waiting = '$stage… ${clock.elapsed.inSeconds} 秒';
      notifyListeners();
    }

    showWaiting();
    final ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => showWaiting(),
    );
    try {
      await for (final event in _service.stream(
        apiKey: apiKey,
        thinking: thinking,
        cancelToken: cancel,
        messages: [
          {'role': 'system', 'content': _systemPrompt(text)},
          for (final m in context)
            {'role': m.fromUser ? 'user' : 'assistant', 'content': m.content},
          {'role': 'user', 'content': text},
        ],
      )) {
        switch (event) {
          case DeepSeekText(:final text):
            firstToken ??= clock.elapsed;
            reply
              ..waiting = null
              ..content += text;
          case DeepSeekReasoning(:final text):
            firstToken ??= clock.elapsed;
            reply
              ..waiting = null
              ..thinking += text;
          case DeepSeekUsage():
            usage = event;
          case DeepSeekProgress(stage: final reached):
            stage = reached == DeepSeekStage.queued ? 'DeepSeek 排队中' : '等待回复';
            showWaiting();
            continue;
        }
        notifyListeners();
      }
    } catch (e) {
      if (!reply.cancelled) {
        error = DeepSeekService.describeError(e);
        if (reply.content.isEmpty) {
          reply
            ..failed = true
            ..content = '（$error）';
        }
      }
    }
    ticker.cancel();
    reply.waiting = null;
    clock.stop();
    reply.content = reply.content.trim();
    reply.thinking = reply.thinking.trim();
    reply.stats = ChatStats(
      promptTokens: usage?.promptTokens ?? 0,
      completionTokens: usage?.completionTokens ?? 0,
      firstToken: firstToken ?? clock.elapsed,
      total: clock.elapsed,
    );
    _cancel = null;
    generating = false;
    notifyListeners();
    final failed = reply.failed;
    await DeepSeekBudget.shared.record(
      kind: 'deep_chat',
      status: reply.cancelled
          ? 'cancelled'
          : failed
          ? 'failed'
          : 'ok',
      trigger: '主人说：$text',
      result: reply.content,
      promptTokens: usage?.promptTokens ?? 0,
      completionTokens: usage?.completionTokens ?? 0,
      durationMs: clock.elapsedMilliseconds,
    );
  }

  /// The persona plus the robot's personality, how it feels right now,
  /// what it has been thinking, and the memories worth recalling for
  /// [query] (shared with the rest of the app through [MindStore]).
  String _systemPrompt(String query) {
    final store = brain?.store ?? MindStore.shared;
    final now = DateTime.now();
    store.tick(now);
    final state = store.state;
    final thoughts = store.thoughts.length > 3
        ? store.thoughts.sublist(store.thoughts.length - 3)
        : store.thoughts;
    final memories = store.memoryContext(use: 'chat', query: query);
    return [
      _persona,
      '',
      '小蛛的性格：${store.personality.describe()}',
      '说话方式：${voiceFor(store.personality, state.mood).style}',
      '小蛛此刻的状态（让语气符合它，但不要直接念出这些数值）：',
      state.describe(),
      '情绪：${moodFaces[state.mood]?.label ?? state.mood}；'
          '正想做的事：${state.desire}',
      if (thoughts.isNotEmpty) '小蛛最近心里想过：',
      for (final t in thoughts) '- “${t.text}”（${ago(t.time, now)}）',
      if (memories.isNotEmpty) '小蛛的记忆（自然地用上，不要逐条复述）：\n$memories',
    ].join('\n');
  }

  void stop() {
    if (!generating) return;
    if (messages.isNotEmpty) messages.last.cancelled = true;
    _cancel?.cancel();
  }

  void clearConversation() {
    if (generating) return;
    messages.clear();
    notifyListeners();
  }

  void clearError() => error = null;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }
}
