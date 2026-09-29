import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:llamadart/llamadart.dart';

import '../data/app_database.dart';
import '../memory/mind_store.dart';
import 'local_model.dart';
import '../memory/personality.dart';
import 'inspiration.dart';
import 'mind_state.dart';
import 'persona.dart';
import 'urge.dart';

/// What the 3D brain shows (see `web_viewer/src/brain.js`).
enum BrainPhase { off, loading, idle, thinking, speaking }

const _systemPrompt =
    '$robotPersona\n'
    '这里是小蛛的“浅层大脑”：你替小蛛产生此刻的一个念头（内心独白，不说出口）。\n'
    '要求：\n'
    '- thought：用“我”自称，一句话，40 字以内。要像一台聪明的机器人在想事：有观察、有推理、'
    '有判断或打算，具体、有信息量；不要空洞抒情，不要只说“好想主人”“好无聊”。\n'
    '- 只能依据给出的信息，不编造没发生的事，也不编造不存在的读数。\n'
    '- 必须按“这次的方向”来想；不能用“禁止的开头”，也不能换个说法重复已经想过的内容。\n'
    '- mood：此刻的情绪。desire：接下来最想做的事。'
    'next：想完之后是马上接着想、过一会儿再想，还是先不想了。'
    'concern：此刻惦记、打算之后继续跟进的事（12 字以内，没有就留空）。\n'
    '风格示例（只学风格，不要照抄）：\n'
    '- 主人今天打开了 5 次 App 却没让我动，可能在忙，我先安静待命。\n'
    '- 刚做完挥手，左前腿的舵机应该没过热，下次可以试试连做三次。\n'
    '- 蓝牙一直连着，说明主人的手机就在附近。\n'
    '- 猜测：主人晚上来得比白天多。今晚验证一下。\n'
    '- 如果把表情换成“思考”，主人会不会好奇我在算什么？\n'
    '- 今天被戳了 4 次脑袋，这算不算一种打招呼的方式？\n'
    '- 已经 20 分钟没有新指令，趁现在把今天的事按时间排一遍。\n'
    '- 小实验：主人下次打开 App 时我先眨眼，看他会不会注意到。';

final _output = LlamaStructuredOutput<Map<String, dynamic>>.jsonSchema(
  schema: {
    'type': 'object',
    'properties': {
      'thought': {'type': 'string', 'minLength': 4, 'maxLength': 48},
      'mood': {'type': 'string', 'enum': moodFaces.keys.toList()},
      'desire': {'type': 'string', 'enum': desires},
      'next': {'type': 'string', 'enum': thinkRhythms.keys.toList()},
      'concern': {'type': 'string', 'maxLength': 16},
    },
    'required': ['thought', 'mood', 'desire', 'next', 'concern'],
    'additionalProperties': false,
  },
  decoder: (json) => json,
);

/// One attempt's plan: what to think about.
typedef _Plan = ({
  String angle,
  Inspiration? inspiration,
  List<String> banned,
  double temperature,
});

/// The robot's shallow brain: inner-voice thoughts from the on-device
/// model, shaped by the robot's personality, inner state and memories from
/// [MindStore]. *When* it thinks is not a timer but its [urge], built up by
/// surprises, feelings and drives (see [ThinkingUrge]). Each thought picks
/// a mood (shown as the robot's face), a desire and how soon to think
/// again, feeds back into the state, and is logged in [AppDatabase].
class ShallowBrain extends ChangeNotifier with WidgetsBindingObserver {
  ShallowBrain({LocalModel? model, MindStore? store})
    : model = model ?? LocalModel.shared,
      store = store ?? MindStore.shared;

  final LocalModel model;
  final MindStore store;

  bool _holding = false;
  bool _thinking = false;
  bool _speaking = false;
  bool _foreground = true;
  bool _disposed = false;
  Timer? _tick;
  DateTime _lastTick = DateTime.now();
  DateTime? _lastThoughtAt;
  double _shownUrge = 0;
  final _random = math.Random();

  /// Decides when to think.
  final urge = ThinkingUrge();
  final _inspiration = InspirationService();
  String? _lastNext;

  /// Real facts about the body for the prompt (link, face, last command),
  /// provided by the home page.
  List<String> Function()? senses;

  /// What the camera sees, provided by the robot's eyes.
  String Function()? sight;
  double get urgeThreshold => ThinkingUrge.thresholdFor(state);
  bool get asleep => ThinkingUrge.isAsleep(state);

  MindState get state => store.state;
  List<MindEvent> get events => store.events;
  List<Thought> get thoughts => store.thoughts;
  bool get enabled => store.brainEnabled;

  /// Called with the face to show when a thought lands (and `talk_` faces
  /// while it is being "said").
  void Function(String face)? onFace;

  /// Latest thought for the bubble, and a counter so the same text can be
  /// shown again.
  Thought? get latest => thoughts.isEmpty ? null : thoughts.last;
  int bubbleSerial = 0;

  BrainPhase get phase {
    if (!enabled) return BrainPhase.off;
    if (_thinking) return BrainPhase.thinking;
    if (!model.isReady) {
      return model.status == ModelStatus.downloading ||
              model.status == ModelStatus.loading
          ? BrainPhase.loading
          : BrainPhase.off;
    }
    return _speaking ? BrainPhase.speaking : BrainPhase.idle;
  }

  bool get isThinking => _thinking;

  /// Loads the shared memory and resumes thinking if it was on.
  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    model.addListener(_onModel);
    store.addListener(notifyListeners);
    await store.init();
    if (_disposed) return;
    _greet();
    if (enabled) await _start();
    unawaited(store.maybeAutoAnalyze());
    notifyListeners();
  }

  /// Turns thinking on (loading the model) or off. Returns false when the
  /// model has not been downloaded yet.
  Future<bool> setEnabled(bool value) async {
    if (value == enabled) return true;
    if (value && !await model.isDownloaded()) return false;
    store.setBrainEnabled(value);
    if (value) {
      note(EventKind.wake, '我醒过来了，脑袋开始转了', arousal: 0.2);
      await _start();
    } else {
      _stop();
    }
    notifyListeners();
    return true;
  }

  Future<void> _start() async {
    if (!_holding) {
      _holding = true;
      unawaited(model.acquire());
    }
    _lastTick = DateTime.now();
    _tick ??= Timer.periodic(const Duration(seconds: 2), (_) => _onTick());
  }

  void _stop() {
    _tick?.cancel();
    _tick = null;
    if (_holding) {
      _holding = false;
      model.release();
    }
  }

  /// Records something that happened to the robot; how surprising it is
  /// (and how much it moved the robot's feelings) feeds the urge to think.
  void note(
    EventKind kind,
    String text, {
    double energy = 0,
    double boredom = 0,
    double social = 0,
    double curiosity = 0,
    double valence = 0,
    double arousal = 0,
  }) {
    final valenceBefore = state.valence;
    final arousalBefore = state.arousal;
    store.note(
      kind,
      text,
      energy: energy,
      boredom: boredom,
      social: social,
      curiosity: curiosity,
      valence: valence,
      arousal: arousal,
    );
    urge.onEvent(
      kind,
      text,
      DateTime.now(),
      feelingChange:
          (state.valence - valenceBefore).abs() +
          (state.arousal - arousalBefore).abs(),
    );
    _publishUrge();
  }

  /// The owner poked the brain: think right away.
  void poke() {
    note(EventKind.poke, '主人戳了戳我的脑袋', social: -0.1, arousal: 0.2);
    urge.force('主人戳了戳我的脑袋', state, DateTime.now(), lastThought: _lastThoughtAt);
    _publishUrge();
  }

  /// Something that deserves a thought right away (a gesture, a reminder).
  void focus(String reason) {
    urge.force(reason, state, DateTime.now(), lastThought: _lastThoughtAt);
    _publishUrge();
  }

  /// The bubble finished showing the latest thought.
  void bubbleDone() {
    if (!_speaking) return;
    _speaking = false;
    onFace?.call(state.mood);
    notifyListeners();
  }

  void _onTick() {
    final now = DateTime.now();
    final seconds = now.difference(_lastTick).inMilliseconds / 1000;
    _lastTick = now;
    if (!_foreground || !enabled) return;
    store.tick(now);
    if (_thinking) return;
    urge.grow(seconds, state, now);
    if (model.isReady && urge.shouldFire(seconds, state, now)) {
      unawaited(_think());
    } else {
      _publishUrge();
    }
  }

  /// Tells listeners (the 3D brain's spark rate) when the urge moved.
  void _publishUrge() {
    if ((urge.value - _shownUrge).abs() < 0.03) return;
    _shownUrge = urge.value;
    notifyListeners();
  }

  void _onModel() {
    if (enabled) notifyListeners();
  }

  Future<void> _think() async {
    _thinking = true;
    _speaking = false;
    notifyListeners();
    final now = DateTime.now();
    store.tick(now);
    final trigger =
        '冲动 ${urge.value.toStringAsFixed(2)}'
        '（阈值 ${urgeThreshold.toStringAsFixed(2)}）：${urge.describe()}';
    String? next;
    var status = 'failed';
    var resultText = '';
    ({Map<String, dynamic> json, LlmStats stats})? last;
    try {
      // A small model echoes whatever it saw before. So earlier thoughts
      // are never quoted, only their openings banned; every attempt gets
      // its own angle; and a near-copy of a recent thought is thrown away
      // and retried once under different conditions.
      final usedAngles = <String>{};
      final banned = _openings(_recentThoughts(6));
      var plan = _plan(now, usedAngles, banned, temperature: 0.95);
      for (var attempt = 0; attempt < 2; attempt++) {
        final result = last = await _generate(
          _prompt(now, plan),
          temperature: plan.temperature,
        );
        final text = (result.json['thought'] as String? ?? '').trim();
        if (text.isEmpty || _isRepeat(text)) {
          status = 'repeat';
          resultText = text;
          plan = _plan(
            now,
            usedAngles,
            [...banned, ?_opening(text)],
            temperature: 1.15,
            forceInspiration: true,
          );
          continue;
        }
        next = thinkRhythms.containsKey(result.json['next'])
            ? result.json['next'] as String
            : null;
        status = 'ok';
        resultText = text;
        final mood = moodFaces.containsKey(result.json['mood'])
            ? result.json['mood'] as String
            : 'idle';
        final desire = desires.contains(result.json['desire'])
            ? result.json['desire'] as String
            : state.desire;
        state.settle(mood: mood, desire: desire);
        final concern = (result.json['concern'] as String? ?? '').trim();
        if (concern.isNotEmpty) store.setConcern(concern, now);
        if (plan.inspiration case final inspiration?) {
          store.markInspirationUsed(inspiration);
        }
        store.addThought(
          Thought(
            time: now,
            text: text,
            mood: mood,
            desire: desire,
            totalMs: result.stats.total.inMilliseconds,
            firstTokenMs: result.stats.firstToken.inMilliseconds,
            promptTokens: result.stats.promptTokens,
            completionTokens: result.stats.completionTokens,
          ),
        );
        _lastNext = next;
        _speaking = true;
        bubbleSerial++;
        onFace?.call(mood == 'idle' ? 'idle' : 'talk_$mood');
        break;
      }
      // Still repeating: there is nothing new to think about; rest a while.
      if (status == 'repeat') next = '先不想了';
    } catch (e) {
      status = 'failed';
      resultText = '$e';
    } finally {
      _lastThoughtAt = DateTime.now();
      urge.fired(_lastThoughtAt!, next: next);
      _shownUrge = urge.value;
      _thinking = false;
      if (!_disposed) notifyListeners();
    }
    final stats = last?.stats;
    await AppDatabase.shared.insertRun(
      BrainRun(
        time: now,
        kind: 'think',
        status: status,
        trigger: trigger,
        result: resultText,
        mood: status == 'ok' ? state.mood : null,
        desire: status == 'ok' ? state.desire : null,
        next: next,
        durationMs: DateTime.now().difference(now).inMilliseconds,
        promptTokens: stats?.promptTokens ?? 0,
        completionTokens: stats?.completionTokens ?? 0,
      ),
    );
    unawaited(_inspiration.maybeRefill());
  }

  _Plan _plan(
    DateTime now,
    Set<String> usedAngles,
    List<String> banned, {
    required double temperature,
    bool forceInspiration = false,
  }) {
    final angle = _pickAngle(now, exclude: usedAngles);
    usedAngles.add(angle);
    final seeds = store.unusedInspirations;
    final useSeed =
        seeds.isNotEmpty && (forceInspiration || _random.nextDouble() < 0.45);
    return (
      angle: angle,
      inspiration: useSeed ? seeds[_random.nextInt(seeds.length)] : null,
      banned: banned,
      temperature: temperature,
    );
  }

  List<Thought> _recentThoughts(int n) =>
      thoughts.length > n ? thoughts.sublist(thoughts.length - n) : thoughts;

  /// The first few characters of a thought, which a small model tends to
  /// reuse verbatim.
  static String? _opening(String text) {
    final clean = text.replaceAll(RegExp(r'[\s，。！？、,.!?~～]'), '');
    return clean.length < 3
        ? null
        : clean.substring(0, math.min(5, clean.length));
  }

  static List<String> _openings(List<Thought> list) =>
      {for (final t in list) ?_opening(t.text)}.toList();

  Future<({Map<String, dynamic> json, LlmStats stats})> _generate(
    String prompt, {
    double temperature = 0.95,
  }) async {
    final clock = Stopwatch()..start();
    Duration? firstToken;
    LlamaGenerationUsage? usage;
    final content = await model.run((engine) async {
      clock.reset();
      final buffer = StringBuffer();
      await for (final chunk in engine.create(
        [
          const LlamaChatMessage.fromText(
            role: LlamaChatRole.system,
            text: _systemPrompt,
          ),
          LlamaChatMessage.fromText(role: LlamaChatRole.user, text: prompt),
        ],
        params: GenerationParams(
          maxTokens: 200,
          temp: temperature,
          topP: 0.95,
          topK: 50,
          penalty: 1.05,
          presencePenalty: 1.0,
        ),
        enableThinking: false,
        responseFormat: _output.responseFormat,
      )) {
        usage = chunk.usage ?? usage;
        final text = chunk.choices.isEmpty
            ? null
            : chunk.choices.first.delta.content;
        if (text == null || text.isEmpty) continue;
        firstToken ??= clock.elapsed;
        buffer.write(text);
      }
      return buffer.toString();
    });
    clock.stop();
    return (
      json: jsonDecode(content) as Map<String, dynamic>,
      stats: LlmStats(
        promptTokens: usage?.promptTokens ?? 0,
        completionTokens: usage?.completionTokens ?? 0,
        firstToken: usage?.timeToFirstToken ?? firstToken ?? clock.elapsed,
        total: usage?.duration ?? clock.elapsed,
      ),
    );
  }

  /// Whether [text] is close to one of the recent thoughts (character
  /// bigram overlap), or starts the same way.
  bool _isRepeat(String text) {
    Set<String> grams(String value) {
      final chars = value.replaceAll(RegExp(r'[\s\p{P}~～]', unicode: true), '');
      return {
        for (var i = 0; i + 1 < chars.length; i++) chars.substring(i, i + 2),
      };
    }

    final mine = grams(text);
    if (mine.isEmpty) return false;
    final opening = _opening(text);
    for (final t in _recentThoughts(10)) {
      if (opening != null && opening == _opening(t.text)) return true;
      final other = grams(t.text);
      final union = mine.union(other).length;
      if (union > 0 && mine.intersection(other).length / union > 0.4) {
        return true;
      }
    }
    return false;
  }

  /// What this thought should be about, weighted by the robot's state and
  /// what it has to work with.
  String _pickAngle(DateTime now, {Set<String> exclude = const {}}) {
    final recentEvent =
        events.isNotEmpty &&
        now.difference(events.last.time) < const Duration(minutes: 10);
    final hasConcern = store.activeConcern(now) != null;
    final hasMemory = store.longTerm.any((m) => m.usableAt(now));
    final weights = <String, double>{
      '观察并推理：从最近发生的事推测主人在做什么、为什么': recentEvent ? 2.0 : 0.5,
      '找规律：从今天的数字或记忆里发现一个规律或异常': 0.8,
      '身体自检：挑腿、舵机、屏幕、蓝牙连接中的一样检查一下': 0.5 + (1 - state.energy),
      '定一个具体的小实验或小计划，说清楚打算怎么做': 0.5 + state.boredom * 1.5,
      '提出一个自己想弄明白的问题': 0.4 + state.curiosity * 1.5,
      '推进惦记的事：想想进展如何、下一步做什么': hasConcern ? 2.5 : 0,
      '对主人的一个判断，或打算对主人做的事': 0.5 + state.social * 1.2,
      '机器人式的幽默或自嘲': 0.6,
      '回顾一条记忆，得出一点新想法': hasMemory ? 1.0 : 0.2,
      '对现在的时间和接下来安排的判断': 0.5,
      '说出此刻的情绪和它的原因': 0.3 + state.valence.abs(),
    }..removeWhere((angle, w) => exclude.contains(angle) || w <= 0);
    final total = weights.values.fold<double>(0, (a, b) => a + b);
    var roll = _random.nextDouble() * total;
    for (final entry in weights.entries) {
      roll -= entry.value;
      if (roll <= 0) return entry.key;
    }
    return weights.keys.last;
  }

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  String _prompt(DateTime now, _Plan plan) {
    final hour = now.hour;
    final period = hour < 5
        ? '深夜'
        : hour < 9
        ? '早上'
        : hour < 12
        ? '上午'
        : hour < 14
        ? '中午'
        : hour < 18
        ? '下午'
        : hour < 22
        ? '晚上'
        : '深夜';
    final clock =
        '${hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    // The same event repeated (e.g. many app opens) is one line with a
    // count, so it does not drown everything else.
    final groups = <String, ({int count, DateTime last})>{};
    for (final e in events) {
      if (now.difference(e.time) > const Duration(minutes: 30)) continue;
      final old = groups[e.text];
      groups[e.text] = (count: (old?.count ?? 0) + 1, last: e.time);
    }
    final recent = groups.entries.toList()
      ..sort((a, b) => b.value.last.compareTo(a.value.last));
    final today = DayStats.of(now, events, thoughts);
    final memories = store.memoryContext(
      use: 'thought',
      query: [
        for (final e in recent.take(4)) e.key,
        plan.angle,
        ?plan.inspiration?.seed,
      ].join(' '),
    );
    final concern = store.activeConcern(now);
    final previous = thoughts.isEmpty ? null : thoughts.last;
    final chain =
        _lastNext == '马上接着想' &&
        previous != null &&
        now.difference(previous.time) < const Duration(minutes: 5);
    return [
      '现在是星期${_weekdays[now.weekday - 1]}$period $clock。',
      '我的性格：${store.personality.describe()}',
      '我此刻的状态：',
      state.describe(),
      '正在想做的事：${state.desire}（已经 ${span(now.difference(state.desireSince))}）',
      if (concern != null)
        '我惦记的事：$concern（${span(now.difference(store.concernSince!))}前开始）',
      ...?senses?.call(),
      ?sight?.call(),
      '今天的数据：主人来看了 ${today.visits} 次，互动 ${today.interactions} 次'
          '（戳脑袋 ${today.pokes}、换表情 ${today.faces}、动作 ${today.commands}、聊天 ${today.chats}），'
          '我想了 ${today.thoughts} 次。',
      if (memories.isNotEmpty) memories,
      '最近 30 分钟发生的事：',
      if (recent.isEmpty) '- 没发生什么新鲜事',
      for (final e in recent.take(6))
        '- ${e.key}（${e.value.count > 1 ? '${e.value.count} 次，' : ''}最近一次${ago(e.value.last, now)}）',
      if (chain)
        '我刚才在想：「${previous.text}」。这次沿着它往下推一步：得出结论、提出下一个问题或决定做点什么，不要重复原话。',
      if (plan.inspiration case final inspiration?)
        '可以借用的灵感：${inspiration.seed}',
      if (plan.banned.isNotEmpty)
        '禁止的开头：${plan.banned.map((b) => '「$b」').join('、')}',
      '这次的方向：${plan.angle}。',
    ].join('\n');
  }

  /// On app start or return: note how long the owner was away.
  void _greet() {
    final now = DateTime.now();
    final away = now.difference(state.updatedAt);
    if (away > const Duration(hours: 3)) {
      note(
        EventKind.absence,
        '主人打开App来看我了，距离上次见面过了 ${span(away)}',
        social: -0.3,
        valence: 0.3,
        arousal: 0.3,
      );
    } else if (away > const Duration(minutes: 10)) {
      note(
        EventKind.visit,
        '主人打开App来看我了，隔了 ${span(away)}',
        social: -0.2,
        valence: 0.2,
      );
    } else {
      note(EventKind.visit, '主人打开App来看我了', social: -0.1, valence: 0.1);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) {
      _greet();
      unawaited(store.maybeAutoAnalyze());
    } else {
      store.tick();
      unawaited(store.flush());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    model.removeListener(_onModel);
    store.removeListener(notifyListeners);
    _stop();
    unawaited(store.flush());
    super.dispose();
  }
}
