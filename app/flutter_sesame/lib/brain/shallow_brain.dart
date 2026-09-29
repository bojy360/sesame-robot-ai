import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:llamadart/llamadart.dart';

import '../data/app_database.dart';
import '../memory/mind_store.dart';
import 'local_model.dart';
import 'mind_state.dart';
import 'urge.dart';

/// What the 3D brain shows (see `web_viewer/src/brain.js`).
enum BrainPhase { off, loading, idle, thinking, speaking }

const _systemPrompt = '''
你是「小蛛」的内心。小蛛是一只住在主人桌面上的四足小机器人，像一只小动物。它有一块表情屏幕，会走路、挥手、跳舞，但不会说话，只在心里想。
每次我会告诉你小蛛的性格、此刻的状态、记忆和最近发生的事，你替它产生此刻的一个念头。
要求：
- thought：第一人称的内心独白，用“我”自称，不要说“小蛛”，口语化，像小动物的小心思，不超过30个字，可以有拟声词和小情绪，要符合它的性格。
- 念头要符合此刻的状态、记忆和最近发生的事；没什么新鲜事时，可以自发冒出一个小念头。
- 不要重复之前的念头，不要说自己是AI或模型，不要编造没有发生的事。
- mood：此刻的情绪。desire：接下来最想做的事。
- next：想完这个之后，是还想马上接着想（比如正惦记着什么、心里有事），过一会儿再想，还是先不想了（比如困了、正开心地玩、没什么好想的）。''';

final _output = LlamaStructuredOutput<Map<String, dynamic>>.jsonSchema(
  schema: {
    'type': 'object',
    'properties': {
      'thought': {'type': 'string', 'minLength': 2, 'maxLength': 40},
      'mood': {'type': 'string', 'enum': moodFaces.keys.toList()},
      'desire': {'type': 'string', 'enum': desires},
      'next': {'type': 'string', 'enum': thinkRhythms.keys.toList()},
    },
    'required': ['thought', 'mood', 'desire', 'next'],
    'additionalProperties': false,
  },
  decoder: (json) => json,
);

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
      // A small model tends to echo earlier thoughts; each attempt gets its
      // own angle, and a near-copy of a recent thought is thrown away.
      final used = <String>{};
      for (var attempt = 0; attempt < 2; attempt++) {
        final angle = _pickAngle(now, exclude: used);
        used.add(angle);
        final result = last = await _generate(_prompt(now, angle));
        final text = (result.json['thought'] as String? ?? '').trim();
        if (text.isEmpty) continue;
        if (_isRepeat(text)) {
          status = 'repeat';
          resultText = text;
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
        _speaking = true;
        bubbleSerial++;
        onFace?.call(mood == 'idle' ? 'idle' : 'talk_$mood');
        break;
      }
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
  }

  Future<({Map<String, dynamic> json, LlmStats stats})> _generate(
    String prompt,
  ) async {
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
        params: const GenerationParams(
          maxTokens: 160,
          temp: 1.0,
          topP: 0.92,
          topK: 40,
          penalty: 1.0,
          presencePenalty: 0.8,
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

  /// Whether [text] is close to one of the last few thoughts (character
  /// bigram overlap).
  bool _isRepeat(String text) {
    Set<String> grams(String value) {
      final chars = value.replaceAll(RegExp(r'[\s\p{P}~～]', unicode: true), '');
      return {
        for (var i = 0; i + 1 < chars.length; i++) chars.substring(i, i + 2),
      };
    }

    final mine = grams(text);
    if (mine.isEmpty) return false;
    final recent = thoughts.length > 6
        ? thoughts.sublist(thoughts.length - 6)
        : thoughts;
    for (final t in recent) {
      final other = grams(t.text);
      final shared = mine.intersection(other).length;
      final union = mine.union(other).length;
      if (union > 0 && shared / union > 0.45) return true;
    }
    return false;
  }

  /// What this thought should be about, weighted by how the robot feels and
  /// whether anything happened lately.
  String _pickAngle(DateTime now, {Set<String> exclude = const {}}) {
    final recentEvent =
        events.isNotEmpty &&
        now.difference(events.last.time) < const Duration(minutes: 5);
    final weights = <String, double>{
      '回想刚才发生的一件事，说说自己的感受': recentEvent ? 3 : 0.3,
      '想想主人，对主人的一个小心思': 0.5 + state.social * 2,
      '留意自己身体的感觉，比如腿、电量、屏幕、关节': 0.4 + (1 - state.energy) * 2,
      '对身边的某样东西好奇（桌面、灯光、声音、影子…）': 0.4 + state.curiosity * 2,
      '想做一个具体的小动作，比如伸懒腰、转圈、挥手、跳舞': 0.4 + state.boredom * 1.5,
      '冒出一个天马行空的小幻想': 0.3 + state.boredom * 1.5,
      '一句小小的抱怨或撒娇': 0.3 + (state.valence < 0 ? 1.5 : 0.2),
      '对现在这个时间段的感受': 0.6,
      '给自己定一个今天想完成的小目标': 0.5,
    }..removeWhere((angle, _) => exclude.contains(angle));
    final total = weights.values.fold<double>(0, (a, b) => a + b);
    var roll = _random.nextDouble() * total;
    for (final entry in weights.entries) {
      roll -= entry.value;
      if (roll <= 0) return entry.key;
    }
    return weights.keys.last;
  }

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  String _prompt(DateTime now, String angle) {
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
    final recent = events
        .where((e) => now.difference(e.time) < const Duration(minutes: 30))
        .toList();
    final shown = recent.length > 6
        ? recent.sublist(recent.length - 6)
        : recent;
    final previous = thoughts.length > 3
        ? thoughts.sublist(thoughts.length - 3)
        : thoughts;
    final memories = store.memoryContext(
      use: 'thought',
      query: [for (final e in shown) e.text, angle].join(' '),
    );
    return [
      '现在是星期${_weekdays[now.weekday - 1]}$period $clock。',
      '小蛛的性格：${store.personality.describe()}',
      '小蛛此刻的状态：',
      state.describe(),
      '正在想做的事：${state.desire}（已经 ${span(now.difference(state.desireSince))}）',
      if (memories.isNotEmpty) memories,
      '最近发生的事：',
      if (shown.isEmpty) '- 没发生什么新鲜事',
      for (final e in shown) '- ${ago(e.time, now)}，${e.text}',
      if (previous.isNotEmpty) '已经想过的（这次必须想点别的，别用相同的开头和说法）：',
      for (final t in previous) '- “${t.text}”',
      '这次念头的方向：$angle。',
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
