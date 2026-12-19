import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:llamadart/llamadart.dart';

import '../data/app_database.dart';
import '../memory/mind_store.dart';
import 'local_model.dart';
import '../memory/personality.dart';
import '../memory/recall.dart';
import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';
import 'doodle.dart';
import 'doodle_artist.dart';
import 'inspiration.dart';
import 'mind_state.dart';
import 'persona.dart';
import 'urge.dart';

/// Firmware face (`firmware/face-bitmaps.h`) looped on the robot's OLED
/// while a thought is being generated.
const thinkingFace = 'brainstorm';

/// What the 3D brain shows (see `web_viewer/src/brain.js`).
enum BrainPhase { off, loading, idle, thinking, speaking }

const _systemPrompt =
    '$robotPersona\n'
    '你是小蛛的“浅层大脑”，替它冒出此刻的一个念头（心里话，不说出口）。\n'
    '规则：\n'
    '- thought：用“我”自称，一句完整的话，30 字左右、不超过 40 字，口语、生动、有性格，按给出的“说话方式”来说。\n'
    '- 只围绕“这次想”和给出的素材，不编造没发生的事。\n'
    '- 不要像报告：别用“我注意到”“这可能是”“有趣的规律”“根据”开头，别罗列数字。\n'
    '- mood：此刻的情绪。desire：接下来最想做的事。'
    'next：想完之后是马上接着想、过一会儿再想，还是先不想了。'
    'concern：此刻惦记、之后想继续跟进的事（10 字以内，没有就留空）。';

final _output = LlamaStructuredOutput<Map<String, dynamic>>.jsonSchema(
  schema: {
    'type': 'object',
    'properties': {
      // The grammar closes the string at maxLength, cutting the sentence off
      // mid-word; the prompt asks for ≤40 characters, so this is only a
      // runaway guard the model should never reach.
      'thought': {'type': 'string', 'minLength': 4, 'maxLength': 100},
      'mood': {'type': 'string', 'enum': moodFaces.keys.toList()},
      'desire': {'type': 'string', 'enum': desires},
      'next': {'type': 'string', 'enum': thinkRhythms.keys.toList()},
      'concern': {'type': 'string', 'maxLength': 12},
    },
    'required': ['thought', 'mood', 'desire', 'next', 'concern'],
    'additionalProperties': false,
  },
  decoder: (json) => json,
);

/// What one thought is about: a single thing to attend to, with only the
/// material that belongs to it. Different foci give the model different
/// inputs, which is what keeps a small model from repeating itself.
class _Focus {
  const _Focus(
    this.key,
    this.task,
    this.material,
    this.weight, {
    this.inspiration,
    this.memoryKey,
  });

  /// Identity for "attention fatigue" (recently thought about → avoided).
  final String key;
  final String task;
  final List<String> material;
  final double weight;
  final Inspiration? inspiration;
  final String? memoryKey;
}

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

  /// Completes when the bubble showing the latest thought closes.
  Completer<void>? _bubbleClosed;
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

  /// When each focus was last thought about.
  final _attended = <String, DateTime>{};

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

  /// Called when a thought lands with its mood and desire; [moodChanged]
  /// says whether the mood differs from before the thought.
  void Function(String mood, String desire, {required bool moodChanged})?
  onSettle;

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
  bool get isDrawing => artist.busy;

  /// The home page's picture bubble is up: a picture is being drawn, or the
  /// latest one has not been closed. The robot's screen mirrors it
  /// (`DoodleMirror`), so faces and motions leave the screen alone.
  bool get showsDoodle => isDrawing || (doodle != null && !store.doodleHidden);

  /// Draws pictures for the owner with DeepSeek, pixel by pixel; the home
  /// page's bubble watches it directly.
  final artist = DoodleArtist();
  DoodlePhase _artistPhase = DoodlePhase.idle;

  /// The latest picture the robot drew for the owner.
  Doodle? get doodle => store.doodle;

  /// Least time between two pictures drawn on its own.
  static const doodleGap = Duration(minutes: 30);

  /// Chance of drawing after a thought once [doodleGap] has passed and a
  /// motive is strong enough.
  static const doodleChance = 0.35;

  /// Loads the shared memory and resumes thinking if it was on.
  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    model.addListener(_onModel);
    store.addListener(notifyListeners);
    artist.addListener(_onArtist);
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
    _closeBubble();
    if (!_speaking) return;
    _speaking = false;
    onFace?.call(state.mood);
    notifyListeners();
  }

  void _closeBubble() {
    _bubbleClosed?.complete();
    _bubbleClosed = null;
  }

  void _onTick() {
    final now = DateTime.now();
    final seconds = now.difference(_lastTick).inMilliseconds / 1000;
    _lastTick = now;
    if (!_foreground || !enabled) return;
    store.tick(now);
    // No thoughts while drawing: the picture is what it is up to.
    if (_thinking || artist.busy) return;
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

  /// Only phase changes concern the brain's listeners; single pixels are
  /// for the bubble.
  void _onArtist() {
    if (artist.phase == _artistPhase) return;
    _artistPhase = artist.phase;
    notifyListeners();
  }

  void _onModel() {
    if (enabled) notifyListeners();
  }

  Future<void> _think() async {
    _thinking = true;
    _speaking = false;
    _closeBubble();
    notifyListeners();
    // The robot's screen shows the thinking animation until the thought
    // lands (then its mood's talking face) or fails (its mood again).
    onFace?.call(thinkingFace);
    final now = DateTime.now();
    store.tick(now);
    final urgeText =
        '冲动 ${urge.value.toStringAsFixed(2)}'
        '（阈值 ${urgeThreshold.toStringAsFixed(2)}）：${urge.describe()}';
    var trigger = urgeText;
    String? next;
    var status = 'failed';
    var resultText = '';
    ({Map<String, dynamic> json, LlmStats stats})? last;
    try {
      // One focus per thought, avoiding what was thought about lately. A
      // thought close to a recent one is still kept and shown, only marked
      // as a repeat in the log, and the robot rests a while after it.
      final focus = _pickFocus(now);
      _attended[focus.key] = now;
      trigger = '$urgeText｜焦点：${focus.task}';
      final result = last = await _generate(
        _prompt(now, focus, [
          ...bannedOpenings,
          ..._openings(_recentThoughts(6)),
        ]),
        temperature: 0.9,
      );
      final text = (result.json['thought'] as String? ?? '').trim();
      resultText = text;
      if (text.isEmpty) {
        status = 'empty';
      } else {
        final repeat = _isRepeat(text);
        status = repeat ? 'repeat' : 'ok';
        next = repeat
            ? '先不想了'
            : thinkRhythms.containsKey(result.json['next'])
            ? result.json['next'] as String
            : null;
        final mood = moodFaces.containsKey(result.json['mood'])
            ? result.json['mood'] as String
            : 'idle';
        final desire = desires.contains(result.json['desire'])
            ? result.json['desire'] as String
            : state.desire;
        final moodBefore = state.mood;
        state.settle(mood: mood, desire: desire);
        final concern = (result.json['concern'] as String? ?? '').trim();
        if (concern.isNotEmpty) store.setConcern(concern, now);
        if (focus.inspiration case final inspiration?) {
          store.markInspirationUsed(inspiration);
        }
        if (focus.memoryKey case final key?) store.noteRecalled(key, now);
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
        if (status == 'ok') {
          onSettle?.call(mood, desire, moodChanged: mood != moodBefore);
        }
      }
      if (status == 'empty') onFace?.call(state.mood);
    } catch (e) {
      status = 'failed';
      resultText = '$e';
      onFace?.call(state.mood);
    } finally {
      _lastThoughtAt = DateTime.now();
      urge.fired(_lastThoughtAt!, next: next);
      _shownUrge = urge.value;
      _thinking = false;
      if (!_disposed) notifyListeners();
    }
    final stats = last?.stats;
    final landed = status == 'ok' || status == 'repeat';
    await AppDatabase.shared.insertRun(
      BrainRun(
        time: now,
        kind: 'think',
        status: status,
        trigger: trigger,
        result: resultText,
        mood: landed ? state.mood : null,
        desire: landed ? state.desire : null,
        next: next,
        durationMs: DateTime.now().difference(now).inMilliseconds,
        promptTokens: stats?.promptTokens ?? 0,
        completionTokens: stats?.completionTokens ?? 0,
      ),
    );
    unawaited(_inspiration.maybeRefill());
    if (status == 'ok') await _maybeDraw(now);
  }

  /// After a thought, sometimes draws a picture for the owner: when a
  /// motive (missing them, hunger…) is strong and the last picture is old.
  Future<void> _maybeDraw(DateTime now) async {
    final last = doodle?.time;
    if (last != null && now.difference(last) < doodleGap) return;
    final motive = pickDoodleMotive(state, now, random: _random);
    if (motive == null || _random.nextDouble() > doodleChance) return;
    // Lets the thought finish showing first; the two bubbles never meet.
    if (_speaking) {
      await (_bubbleClosed ??= Completer()).future.timeout(
        const Duration(seconds: 30),
        onTimeout: () {},
      );
    }
    if (_thinking || _disposed) return;
    await draw(motive: motive, automatic: true);
  }

  /// Has DeepSeek draw a picture for the owner, stroke by stroke (the mind
  /// panel's 画一幅, or after a thought). [motive] is only a hint; what to
  /// draw is up to DeepSeek. [automatic] drawings respect the DeepSeek
  /// budget. Returns why it could not draw, or null once drawn.
  Future<String?> draw({DoodleMotive? motive, bool automatic = false}) async {
    if (artist.busy || _disposed) return '正在画画';
    final budget = DeepSeekBudget.shared;
    if (!await budget.isEnabled()) return 'DeepSeek 已关闭';
    final apiKey = await DeepSeekKeyStore().read();
    if (apiKey == null) return '请先设置 API Key';
    final now = DateTime.now();
    motive ??= pickDoodleMotive(state, now, random: _random);
    final trigger = automatic ? '自动：${motive?.label ?? '想画画'}' : '主人让我画一幅';
    if (automatic) {
      final blocked = await budget.blockReason();
      if (blocked != null) {
        await budget.record(
          kind: 'deep_doodle',
          status: 'blocked',
          trigger: trigger,
          result: blocked,
        );
        return blocked;
      }
    }
    final clock = Stopwatch()..start();
    try {
      final drawn = await artist.draw(
        apiKey: apiKey,
        context: _doodleContext(now, motive),
      );
      store.setDoodle(drawn);
      note(
        EventKind.doodle,
        '我给主人画了${drawn.title.isEmpty ? '一幅画' : drawn.title}'
        '${drawn.intent.isEmpty ? '' : '（${drawn.intent}）'}：${drawn.caption}',
        social: -0.1,
        valence: 0.05,
      );
      await budget.record(
        kind: 'deep_doodle',
        status: 'ok',
        trigger: trigger,
        result: '${drawn.title}｜${drawn.caption}',
        durationMs: clock.elapsedMilliseconds,
      );
      return null;
    } catch (e) {
      final reason = switch (e) {
        StateError(:final message) => message,
        FormatException(:final message) => message,
        TimeoutException(:final message?) => message,
        _ => DeepSeekService.describeError(e),
      };
      await budget.record(
        kind: 'deep_doodle',
        status: reason == '已停止' ? 'cancelled' : 'failed',
        trigger: trigger,
        result: reason,
        durationMs: clock.elapsedMilliseconds,
      );
      return reason;
    }
  }

  /// Stops the picture being drawn; [draw] then returns '已停止'.
  void stopDrawing() => artist.stop();

  /// The robot's state for DeepSeek to decide what to draw.
  String _doodleContext(DateTime now, DoodleMotive? motive) {
    final memories = recallLongTerm(
      store.longTerm,
      use: 'thought',
      limit: 2,
      now: now,
    );
    final concern = store.activeConcern(now);
    final last = doodle;
    return [
      '现在：星期${_weekdays[now.weekday - 1]}${_period(now.hour)} '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}。',
      '我此刻：${moodFaces[state.mood]?.label ?? state.mood}，${_feeling()}，'
          '最想${state.desire}。',
      if (motive != null) '心里最强烈的：${motive.label}。',
      if (concern != null) '惦记的事：$concern。',
      if (thoughts.isNotEmpty) '最近的念头：',
      for (final t in _recentThoughts(3)) '- ${t.text}',
      if (memories.isNotEmpty) '关于主人和我的记忆：',
      for (final m in memories) '- ${m.title}：${m.content}',
      if (last != null && last.title.isNotEmpty) '上次画的是「${last.title}」，这次换个别的。',
      '想好画什么，然后开始画。',
    ].join('\n');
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
          maxTokens: 240,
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

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  static String _period(int hour) => hour < 5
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

  /// Everything there is to think about right now, each with its own
  /// material and weight.
  List<_Focus> _candidates(DateTime now) {
    final list = <_Focus>[];
    // Recent events, the same text merged with a count.
    final groups = <String, ({int count, DateTime last})>{};
    for (final e in events) {
      if (now.difference(e.time) > const Duration(minutes: 30)) continue;
      final old = groups[e.text];
      groups[e.text] = (count: (old?.count ?? 0) + 1, last: e.time);
    }
    final recent = groups.entries.toList()
      ..sort((a, b) => b.value.last.compareTo(a.value.last));
    for (final e in recent.take(3)) {
      final minutes = now.difference(e.value.last).inMinutes;
      list.add(
        _Focus('event:${e.key}', '对刚发生的这件事，说说你的反应或小心思', [
          '${e.key}（${e.value.count > 1 ? '${e.value.count} 次，' : ''}最近一次${ago(e.value.last, now)}）',
        ], minutes < 5 ? 2.2 : 1.0),
      );
    }
    final sightText = sight?.call();
    if (sightText != null &&
        !sightText.contains('没打开') &&
        !sightText.contains('看不到')) {
      list.add(
        _Focus('sight:$sightText', '看看眼前，说说你看到了什么、有什么感觉或想法', [sightText], 1.3),
      );
    }
    final body = senses?.call() ?? const <String>[];
    if (body.isNotEmpty) {
      list.add(
        _Focus(
          'body:${body.join()}',
          '感受一下自己的机器人身体（腿、舵机、屏幕、连接），冒一句',
          body,
          0.5 + (1 - state.energy),
        ),
      );
    }
    final concern = store.activeConcern(now);
    if (concern != null) {
      list.add(
        _Focus('concern:$concern', '想想这件惦记的事进展如何、下一步想干嘛', [
          '惦记的事：$concern（${span(now.difference(store.concernSince!))}了）',
        ], 2.0),
      );
    }
    final previous = thoughts.isEmpty ? null : thoughts.last;
    if (_lastNext == '马上接着想' &&
        previous != null &&
        now.difference(previous.time) < const Duration(minutes: 5)) {
      list.add(
        _Focus(
          'chain:${previous.time.millisecondsSinceEpoch}',
          '接着刚才的想法往下想一步（不要重复原话）',
          ['刚才想的：「${previous.text}」'],
          4.0,
        ),
      );
    }
    for (final m in recallLongTerm(
      store.longTerm,
      use: 'thought',
      limit: 3,
      now: now,
    )) {
      list.add(
        _Focus(
          'memory:${m.key}',
          '想起一件关于主人或自己的事，说说感受或打算',
          ['${m.title}：${m.content}'],
          1.0,
          memoryKey: m.key,
        ),
      );
    }
    for (final m in store.shortTermAt(now).take(4)) {
      list.add(_Focus('short:${m.text}', '想想最近的这件事', [m.text], 0.8));
    }
    for (final seed in store.unusedInspirations.take(3)) {
      list.add(
        _Focus(
          'seed:${seed.seed}',
          '从这个灵感出发想一想',
          ['灵感：${seed.seed}'],
          1.3,
          inspiration: seed,
        ),
      );
    }
    final label = moodFaces[state.mood]?.label ?? state.mood;
    list
      ..add(
        _Focus('mood:${state.mood}', '说说此刻的心情，以及为什么', [
          '心情：$label；${_feeling()}',
        ], 0.5 + state.valence.abs()),
      )
      ..add(
        _Focus('time:${_period(now.hour)}', '对现在这个时间有什么感觉，或想做点什么', [
          '现在是星期${_weekdays[now.weekday - 1]}${_period(now.hour)}',
        ], 0.5),
      )
      ..add(
        _Focus('desire:${state.desire}', '你现在最想「${state.desire}」，说说想怎么做', [
          '已经想了 ${span(now.difference(state.desireSince))}',
        ], 0.6),
      )
      ..add(
        _Focus(
          'daydream',
          '冒出一个天马行空的小脑洞，或者想玩的小游戏',
          const [],
          0.4 + state.boredom * 1.2,
        ),
      );
    final today = DayStats.of(now, events, thoughts);
    list.add(
      _Focus('stats', '从今天和主人相处的情况里想到点什么（不要背数字）', [
        '今天主人来看了 ${today.visits} 次，互动 ${today.interactions} 次',
      ], 0.2),
    );
    return list;
  }

  /// The robot's feelings in a few words.
  String _feeling() {
    final words = [
      if (state.energy < 0.3) '有点累',
      if (state.boredom > 0.7) '很无聊',
      if (state.social > 0.7) '很想主人',
      if (state.curiosity > 0.7) '好奇心满满',
      if (state.arousal > 0.7) '很兴奋',
    ];
    return words.isEmpty ? '还算平静' : words.join('、');
  }

  /// Picks a focus by weight, damping what was attended to lately
  /// (attention gets bored of the same thing, like the urge does).
  _Focus _pickFocus(DateTime now) {
    final weighted = <(_Focus, double)>[];
    for (final focus in _candidates(now)) {
      final last = _attended[focus.key];
      final age = last == null ? null : now.difference(last);
      final fatigue = age == null
          ? 1.0
          : age < const Duration(minutes: 20)
          ? 0.08
          : age < const Duration(hours: 1)
          ? 0.4
          : 1.0;
      weighted.add((focus, focus.weight * fatigue));
    }
    final total = weighted.fold<double>(0, (sum, e) => sum + e.$2);
    var roll = _random.nextDouble() * total;
    for (final (focus, weight) in weighted) {
      roll -= weight;
      if (roll <= 0) return focus;
    }
    return weighted.last.$1;
  }

  String _prompt(DateTime now, _Focus focus, List<String> banned) {
    final voice = voiceFor(store.personality, state.mood, random: _random);
    return [
      '现在：星期${_weekdays[now.weekday - 1]}${_period(now.hour)} '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}。',
      '我此刻：${moodFaces[state.mood]?.label ?? state.mood}，${_feeling()}。',
      '这次想：${focus.task}。',
      if (focus.material.isNotEmpty) '素材：',
      for (final line in focus.material) '- $line',
      '说话方式：${voice.style}。',
      '像这样的语气（只学语气，别照抄）：',
      for (final line in voice.examples) '- $line',
      '别用这些开头：${banned.map((b) => '「$b」').join('、')}',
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
    artist
      ..removeListener(_onArtist)
      ..dispose();
    _stop();
    unawaited(store.flush());
    super.dispose();
  }
}
