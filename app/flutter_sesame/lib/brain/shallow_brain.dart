import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

import 'local_model.dart';
import 'mind_state.dart';

/// What the 3D brain shows (see `web_viewer/src/brain.js`).
enum BrainPhase { off, loading, idle, thinking, speaking }

class Thought {
  Thought({
    required this.time,
    required this.text,
    required this.mood,
    required this.desire,
    this.stats,
  });

  final DateTime time;
  final String text;
  final String mood;
  final String desire;
  final LlmStats? stats;

  Map<String, Object> toJson() => {
    't': time.millisecondsSinceEpoch,
    'x': text,
    'm': mood,
    'd': desire,
    if (stats != null) ...{
      'ms': stats!.total.inMilliseconds,
      'first': stats!.firstToken.inMilliseconds,
      'in': stats!.promptTokens,
      'out': stats!.completionTokens,
    },
  };

  static Thought fromJson(Map<String, dynamic> json) => Thought(
    time: DateTime.fromMillisecondsSinceEpoch(json['t'] as int),
    text: json['x'] as String,
    mood: json['m'] as String? ?? 'idle',
    desire: json['d'] as String? ?? '发呆',
    stats: json['ms'] is int
        ? LlmStats(
            promptTokens: json['in'] as int? ?? 0,
            completionTokens: json['out'] as int? ?? 0,
            firstToken: Duration(milliseconds: json['first'] as int? ?? 0),
            total: Duration(milliseconds: json['ms'] as int),
          )
        : null,
  );
}

const _systemPrompt = '''
你是「小蛛」的内心。小蛛是一只住在主人桌面上的四足小机器人，性格像一只好奇、有点黏人、偶尔闹小脾气的小动物。它有一块表情屏幕，会走路、挥手、跳舞，但不会说话，只在心里想。
每次我会告诉你小蛛此刻的状态和最近发生的事，你替它产生此刻的一个念头。
要求：
- thought：第一人称的内心独白，口语化，像小动物的小心思，不超过30个字，可以有拟声词和小情绪。
- 念头要符合此刻的状态和最近发生的事；没什么新鲜事时，可以自发冒出一个小念头，比如回想刚才的事、对周围好奇、想做点什么。
- 不要重复之前的念头，不要说自己是AI或模型，不要编造没有发生的事。
- mood：此刻的情绪。desire：接下来最想做的事。''';

final _output = LlamaStructuredOutput<Map<String, dynamic>>.jsonSchema(
  schema: {
    'type': 'object',
    'properties': {
      'thought': {'type': 'string', 'minLength': 2, 'maxLength': 40},
      'mood': {'type': 'string', 'enum': moodFaces.keys.toList()},
      'desire': {'type': 'string', 'enum': desires},
    },
    'required': ['thought', 'mood', 'desire'],
    'additionalProperties': false,
  },
  decoder: (json) => json,
);

/// The robot's shallow brain: an inner state that drifts with time and
/// reacts to events, and every minute or so (sooner after something
/// happens) an inner-voice thought from the on-device model. Each thought
/// picks a mood (shown as the robot's face) and a desire, and feeds back
/// into the state.
class ShallowBrain extends ChangeNotifier with WidgetsBindingObserver {
  ShallowBrain({LocalModel? model}) : model = model ?? LocalModel.shared;

  final LocalModel model;
  MindState state = MindState();
  final events = <MindEvent>[];
  final thoughts = <Thought>[];

  bool enabled = false;
  bool _holding = false;
  bool _thinking = false;
  bool _speaking = false;
  bool _foreground = true;
  bool _disposed = false;
  Timer? _tick;
  DateTime _nextThought = DateTime.now();
  DateTime? _lastThoughtAt;
  File? _file;
  final _random = math.Random();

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

  /// Restores the saved mind and resumes thinking if it was on.
  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    model.addListener(_onModel);
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/mind.json');
      if (await _file!.exists()) {
        final json = jsonDecode(await _file!.readAsString());
        enabled = json['enabled'] == true;
        state = MindState.fromJson(json['state'] as Map<String, dynamic>);
        events.addAll([
          for (final e in json['events'] as List? ?? const [])
            MindEvent.fromJson(e as Map<String, dynamic>),
        ]);
        thoughts.addAll([
          for (final t in json['thoughts'] as List? ?? const [])
            Thought.fromJson(t as Map<String, dynamic>),
        ]);
      }
    } catch (e) {
      debugPrint('ShallowBrain: could not restore mind: $e');
    }
    if (_disposed) return;
    _greet();
    if (enabled) await _start();
    notifyListeners();
  }

  /// Turns thinking on (loading the model) or off. Returns false when the
  /// model has not been downloaded yet.
  Future<bool> setEnabled(bool value) async {
    if (value == enabled) return true;
    if (value && !await model.isDownloaded()) return false;
    enabled = value;
    if (value) {
      note('我醒过来了，脑袋开始转了', arousal: 0.2, urgent: true);
      await _start();
    } else {
      _stop();
    }
    notifyListeners();
    unawaited(_save());
    return true;
  }

  Future<void> _start() async {
    if (!_holding) {
      _holding = true;
      unawaited(model.acquire());
    }
    _tick ??= Timer.periodic(const Duration(seconds: 3), (_) => _onTick());
  }

  void _stop() {
    _tick?.cancel();
    _tick = null;
    if (_holding) {
      _holding = false;
      model.release();
    }
  }

  /// Records something that happened to the robot. [urgent] events make it
  /// think soon instead of at the next regular moment.
  void note(
    String text, {
    double energy = 0,
    double boredom = 0,
    double social = 0,
    double curiosity = 0,
    double valence = 0,
    double arousal = 0,
    bool urgent = false,
  }) {
    final now = DateTime.now();
    state
      ..advance(now)
      ..feel(
        energy: energy,
        boredom: boredom,
        social: social,
        curiosity: curiosity,
        valence: valence,
        arousal: arousal,
      );
    events.add(MindEvent(now, text));
    if (events.length > 40) events.removeRange(0, events.length - 40);
    if (urgent) _thinkSoon(const Duration(seconds: 4));
    notifyListeners();
  }

  /// The owner poked the brain: think right away.
  void poke() {
    note('主人戳了戳我的脑袋', social: -0.1, arousal: 0.2);
    _thinkSoon(Duration.zero, minGap: const Duration(seconds: 6));
  }

  /// The bubble finished showing the latest thought.
  void bubbleDone() {
    if (!_speaking) return;
    _speaking = false;
    onFace?.call(state.mood);
    notifyListeners();
  }

  void _thinkSoon(
    Duration delay, {
    Duration minGap = const Duration(seconds: 20),
  }) {
    var at = DateTime.now().add(delay);
    final last = _lastThoughtAt;
    if (last != null && at.isBefore(last.add(minGap))) at = last.add(minGap);
    if (at.isBefore(_nextThought)) _nextThought = at;
  }

  void _scheduleNext() {
    // Sleepy robots think less often.
    final base = state.energy < 0.3 ? 120 : 60;
    _nextThought = DateTime.now().add(
      Duration(seconds: base + _random.nextInt(40)),
    );
  }

  void _onTick() {
    if (!_foreground || !enabled) return;
    state.advance(DateTime.now());
    if (!_thinking && model.isReady && !DateTime.now().isBefore(_nextThought)) {
      unawaited(_think());
    }
  }

  void _onModel() {
    if (enabled) notifyListeners();
  }

  Future<void> _think() async {
    _thinking = true;
    _speaking = false;
    _scheduleNext();
    notifyListeners();
    final now = DateTime.now();
    state.advance(now);
    try {
      // A small model tends to echo earlier thoughts; each attempt gets its
      // own angle, and a near-copy of a recent thought is thrown away.
      final used = <String>{};
      for (var attempt = 0; attempt < 2; attempt++) {
        final angle = _pickAngle(now, exclude: used);
        used.add(angle);
        final result = await _generate(_prompt(now, angle));
        final text = (result.json['thought'] as String? ?? '').trim();
        if (text.isEmpty) continue;
        if (_isRepeat(text)) {
          debugPrint('ShallowBrain: dropped repeat "$text"');
          continue;
        }
        final mood = moodFaces.containsKey(result.json['mood'])
            ? result.json['mood'] as String
            : 'idle';
        final desire = desires.contains(result.json['desire'])
            ? result.json['desire'] as String
            : state.desire;
        state.settle(mood: mood, desire: desire);
        thoughts.add(
          Thought(
            time: now,
            text: text,
            mood: mood,
            desire: desire,
            stats: result.stats,
          ),
        );
        if (thoughts.length > 60) thoughts.removeRange(0, thoughts.length - 60);
        _speaking = true;
        bubbleSerial++;
        onFace?.call(mood == 'idle' ? 'idle' : 'talk_$mood');
        break;
      }
    } catch (e) {
      debugPrint('ShallowBrain: thought failed: $e');
    } finally {
      _lastThoughtAt = DateTime.now();
      _thinking = false;
      if (!_disposed) notifyListeners();
      unawaited(_save());
    }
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
    return [
      '现在是星期${_weekdays[now.weekday - 1]}$period $clock。',
      '小蛛此刻的状态：',
      state.describe(),
      '正在想做的事：${state.desire}（已经 ${span(now.difference(state.desireSince))}）',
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
    final last = state.updatedAt;
    final away = now.difference(last);
    if (away > const Duration(minutes: 10)) {
      note(
        '主人打开App来看我了，距离上次见面过了 ${span(away)}',
        social: -0.3,
        valence: 0.3,
        arousal: 0.3,
        urgent: true,
      );
    } else {
      note('主人打开App来看我了', social: -0.1, valence: 0.1, urgent: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) {
      _greet();
    } else {
      this.state.advance(DateTime.now());
      unawaited(_save());
    }
  }

  Future<void> _save() async {
    final file = _file;
    if (file == null) return;
    try {
      await file.writeAsString(
        jsonEncode({
          'enabled': enabled,
          'state': state.toJson(),
          'events': [for (final e in events) e.toJson()],
          'thoughts': [for (final t in thoughts) t.toJson()],
        }),
      );
    } catch (e) {
      debugPrint('ShallowBrain: could not save mind: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    model.removeListener(_onModel);
    _stop();
    unawaited(_save());
    super.dispose();
  }
}
