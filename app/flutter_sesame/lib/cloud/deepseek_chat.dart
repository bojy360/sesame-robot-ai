import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../agent/agent_tool.dart';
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

const _agentRules =
    '你能直接操作这个 App（下面的工具）。主人让你改什么、做什么时直接调用工具，'
    '不要让主人自己去点；不确定现在的状态就先查看。做完用一句话告诉主人结果，'
    '没改成的要说原因。做不到的就直说。'
    '主人说「做/写/创建/来一个……」想要一个工具、小游戏或小应用（计算器、2048、天气、'
    '记账、倒计时等）时，一定调用 create_mini_app，不要在对话里贴代码，也不要只答应不做；'
    '要改已有的小应用就先 list_mini_apps 找到它，再用 update_mini_app。';

/// Keeps this many earlier messages as context.
const _historyLimit = 20;

/// At most this many requests per message, so tool calls cannot loop.
const _maxRounds = 5;

/// Chat with 小蛛 through DeepSeek (the "deep brain"). When given the
/// shallow brain, the robot's current feelings and recent thoughts go into
/// the prompt, and each thing the owner says is noted as an event. With
/// [tools] it is the app's agent: DeepSeek may call them, and their results
/// go back to it until it answers in words.
class DeepSeekChat extends ChangeNotifier {
  DeepSeekChat({
    this.brain,
    this.tools = const [],
    DeepSeekKeyStore? keys,
    DeepSeekService? service,
  }) : _keys = keys ?? DeepSeekKeyStore(),
       _service = service ?? DeepSeekService();

  final ShallowBrain? brain;
  final List<AgentTool> tools;
  final DeepSeekKeyStore _keys;
  final DeepSeekService _service;
  CancelToken? _cancel;

  /// Answers the reply's open confirm card, if any.
  Completer<bool>? _answer;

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
    var promptTokens = 0;
    var completionTokens = 0;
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
    final conversation = <Map<String, Object>>[
      {'role': 'system', 'content': _systemPrompt(text)},
      for (final m in context)
        {'role': m.fromUser ? 'user' : 'assistant', 'content': m.content},
      {'role': 'user', 'content': text},
    ];
    final toolSpecs = [for (final tool in tools) tool.toJson()];
    try {
      for (var round = 1; round <= _maxRounds; round++) {
        var content = '';
        var reasoning = '';
        var calls = const <DeepSeekToolCall>[];
        await for (final event in _service.stream(
          apiKey: apiKey,
          thinking: thinking,
          cancelToken: cancel,
          messages: conversation,
          // The last round must answer in words.
          tools: round < _maxRounds ? toolSpecs : const [],
        )) {
          switch (event) {
            case DeepSeekText(:final text):
              firstToken ??= clock.elapsed;
              content += text;
              reply
                ..waiting = null
                ..content += text;
            case DeepSeekReasoning(:final text):
              firstToken ??= clock.elapsed;
              reasoning += text;
              reply
                ..waiting = null
                ..thinking += text;
            case DeepSeekToolCalls():
              calls = event.calls;
            case DeepSeekToolProgress(:final name, :final length):
              // A long call (a whole page) takes a while to write.
              firstToken ??= clock.elapsed;
              final tool = tools.where((t) => t.name == name).firstOrNull;
              reply.waiting = '${tool?.busyLabel ?? '准备操作'}… $length 字';
            case DeepSeekUsage():
              promptTokens += event.promptTokens;
              completionTokens += event.completionTokens;
            case DeepSeekProgress(stage: final reached):
              stage = reached == DeepSeekStage.queued ? 'DeepSeek 排队中' : '等待回复';
              showWaiting();
              continue;
          }
          notifyListeners();
        }
        reply.waiting = null;
        if (calls.isEmpty || reply.cancelled) break;
        conversation.add({
          'role': 'assistant',
          'content': content,
          // Thinking mode needs its reasoning back alongside tool calls.
          if (reasoning.isNotEmpty) 'reasoning_content': reasoning,
          'tool_calls': [for (final call in calls) call.toJson()],
        });
        var ended = false;
        for (final call in calls) {
          // A slow tool (writing a page) says how far it has got.
          final progress = tools
              .where((t) => t.name == call.name)
              .firstOrNull
              ?.progress;
          void showProgress() {
            reply.waiting = progress?.value;
            notifyListeners();
          }

          progress?.addListener(showProgress);
          final result = await runAgentTool(
            tools,
            call.name,
            call.arguments,
            approve: (ask) => _ask(reply, ask),
          );
          progress?.removeListener(showProgress);
          reply.waiting = null;
          ended |= result.endsChat;
          reply.actions.add(ChatAction(result.label, ok: result.ok));
          conversation.add({
            'role': 'tool',
            'tool_call_id': call.id,
            'content': result.toModelJson(),
          });
          brain?.note(
            EventKind.chat,
            '主人让我${result.label}',
            social: -0.1,
            valence: result.ok ? 0.1 : -0.05,
          );
        }
        if (ended) {
          if (reply.content.trim().isEmpty) reply.content = '好，DeepSeek 已关闭。';
          break;
        }
        // The words after the tools start on a line of their own.
        if (reply.content.isNotEmpty) reply.content += '\n';
        stage = '等待回复';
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
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      firstToken: firstToken ?? clock.elapsed,
      total: clock.elapsed,
    );
    _cancel = null;
    generating = false;
    notifyListeners();
    final failed = reply.failed;
    await DeepSeekBudget.shared.record(
      kind: tools.isEmpty ? 'deep_chat' : 'deep_agent',
      status: reply.cancelled
          ? 'cancelled'
          : failed
          ? 'failed'
          : 'ok',
      trigger: '主人说：$text',
      result: [
        for (final action in reply.actions)
          '[${action.ok ? '✓' : '✗'}${action.label}]',
        reply.content,
      ].join(' ').trim(),
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      durationMs: clock.elapsedMilliseconds,
    );
  }

  /// Shows [ask] as a card in [reply] and waits for the owner; stopping the
  /// reply counts as no.
  Future<bool> _ask(ChatMessage reply, AgentConfirm ask) async {
    if (reply.cancelled) return false;
    final answer = _answer = Completer<bool>();
    reply.confirm = ChatConfirm(
      title: ask.title,
      detail: ask.detail,
      yes: ask.yes,
      respond: (yes) {
        if (!answer.isCompleted) answer.complete(yes);
      },
    );
    notifyListeners();
    final yes = await answer.future;
    _answer = null;
    reply.confirm = null;
    notifyListeners();
    return yes;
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
      if (tools.isNotEmpty) _agentRules,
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
    if (_answer case final answer? when !answer.isCompleted) {
      answer.complete(false);
    }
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
    if (_answer case final answer? when !answer.isCompleted) {
      answer.complete(false);
    }
    super.dispose();
  }
}
