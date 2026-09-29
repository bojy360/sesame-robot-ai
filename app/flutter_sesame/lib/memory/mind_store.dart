import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../brain/mind_state.dart';
import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';
import 'long_term.dart';
import 'memory_models.dart';
import 'personality.dart';
import 'recall.dart';
import 'short_term.dart';

export 'memory_models.dart';

/// Everything the robot knows about itself and its owner, shared by the
/// whole app: inner state and personality (the base data), events (facts),
/// thoughts, short-term memories (derived locally) and long-term memories
/// (analysed by DeepSeek, admitted by evidence rules).
///
/// Saved as one JSON file in the app's support directory; the same JSON is
/// the backup format.
class MindStore extends ChangeNotifier {
  MindStore._();

  static final shared = MindStore._();

  static const backupFormat = 'sesame-mind';
  static const backupVersion = 1;

  MindState state = MindState();
  Personality personality = Personality();
  final events = <MindEvent>[];
  final thoughts = <Thought>[];
  final longTerm = <LongTermMemory>[];
  bool brainEnabled = false;
  DateTime? lastAnalysisAt;
  String _analysisSignature = '';
  int _nextEventId = 1;

  bool analyzing = false;
  DateTime? _lastBlockedAt;
  String? analysisError;

  File? _file;
  Timer? _saveTimer;
  Future<void>? _loading;
  final _keys = DeepSeekKeyStore();

  Future<void> init() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/memory.json');
      if (await _file!.exists()) {
        _restore(
          jsonDecode(await _file!.readAsString()) as Map<String, dynamic>,
        );
      } else {
        // Before the memory store, the shallow brain kept mind.json.
        final legacy = File('${dir.path}/mind.json');
        if (await legacy.exists()) {
          _restore(
            jsonDecode(await legacy.readAsString()) as Map<String, dynamic>,
          );
          await _saveNow();
        }
      }
    } catch (e) {
      debugPrint('MindStore: could not load memory: $e');
    }
    notifyListeners();
  }

  void _restore(Map<String, dynamic> json) {
    events.clear();
    thoughts.clear();
    longTerm.clear();
    brainEnabled = json['enabled'] == true;
    if (json['state'] is Map<String, dynamic>) {
      state = MindState.fromJson(json['state'] as Map<String, dynamic>);
    }
    personality = Personality.fromJson(
      json['personality'] as Map<String, dynamic>?,
    );
    var fallbackId = 1;
    for (final e in json['events'] as List? ?? const []) {
      events.add(MindEvent.fromJson(e as Map<String, dynamic>, fallbackId++));
    }
    for (final t in json['thoughts'] as List? ?? const []) {
      thoughts.add(Thought.fromJson(t as Map<String, dynamic>));
    }
    for (final m in json['longTerm'] as List? ?? const []) {
      longTerm.add(LongTermMemory.fromJson(m as Map<String, dynamic>));
    }
    lastAnalysisAt = json['lastAnalysisAt'] is int
        ? DateTime.fromMillisecondsSinceEpoch(json['lastAnalysisAt'] as int)
        : null;
    _analysisSignature = json['analysisSignature'] as String? ?? '';
    _nextEventId = events.fold(0, (m, e) => e.id > m ? e.id : m) + 1;
  }

  Map<String, Object?> toJson() => {
    'format': backupFormat,
    'version': backupVersion,
    'exportedAt': DateTime.now().toIso8601String(),
    'enabled': brainEnabled,
    'state': state.toJson(),
    'personality': personality.toJson(),
    'events': [for (final e in events) e.toJson()],
    'thoughts': [for (final t in thoughts) t.toJson()],
    'longTerm': [for (final m in longTerm) m.toJson()],
    'lastAnalysisAt': lastAnalysisAt?.millisecondsSinceEpoch,
    'analysisSignature': _analysisSignature,
  };

  /// Replaces everything with a backup made by [toJson].
  Future<void> importBackup(Map<String, dynamic> json) async {
    if (json['format'] != backupFormat) {
      throw const FormatException('不是小蛛的记忆备份文件');
    }
    _restore(json);
    notifyListeners();
    await _saveNow();
  }

  // --- Events, thoughts, state -------------------------------------------

  static const _traitNudges = <EventKind, Map<String, double>>{
    EventKind.visit: {'clingy': 0.003},
    EventKind.absence: {'clingy': 0.004, 'proud': 0.006},
    EventKind.chat: {'clingy': 0.003, 'curious': 0.002},
    EventKind.face: {'lively': 0.002},
    EventKind.command: {'lively': 0.004},
    EventKind.poke: {'naughty': 0.004},
    EventKind.servo: {'timid': 0.002},
  };

  /// Advances the drives to now, paced by the personality.
  void tick([DateTime? now]) => state.advance(
    now ?? DateTime.now(),
    clingy: personality['clingy'],
    lively: personality['lively'],
  );

  MindEvent note(
    EventKind kind,
    String text, {
    double energy = 0,
    double boredom = 0,
    double social = 0,
    double curiosity = 0,
    double valence = 0,
    double arousal = 0,
  }) {
    final now = DateTime.now();
    tick(now);
    state.feel(
      energy: energy,
      boredom: boredom,
      social: social,
      curiosity: curiosity,
      valence: valence,
      arousal: arousal,
    );
    final event = MindEvent(
      id: _nextEventId++,
      time: now,
      kind: kind,
      text: text,
    );
    events.add(event);
    _pruneEvents(now);
    final nudge = _traitNudges[kind];
    if (nudge != null) personality.nudge(nudge, now);
    _changed();
    return event;
  }

  void addThought(Thought thought) {
    thoughts.add(thought);
    if (thoughts.length > 200) thoughts.removeRange(0, thoughts.length - 200);
    personality.nudge({
      if (thought.mood == 'sad' || thought.mood == 'angry') 'proud': 0.002,
      if (thought.mood == 'excited' || thought.mood == 'happy') 'lively': 0.001,
      if (thought.mood == 'surprised') 'timid': 0.001,
      if (thought.desire == '探索' || thought.desire == '观察') 'curious': 0.002,
      if (thought.desire == '撒娇' || thought.desire == '找主人玩') 'clingy': 0.001,
    }, thought.time);
    _changed();
  }

  void setBrainEnabled(bool value) {
    brainEnabled = value;
    _changed();
  }

  void touch() => _changed();

  void _pruneEvents(DateTime now) {
    final cutoff = now.subtract(const Duration(days: 30));
    events.removeWhere((e) => e.time.isBefore(cutoff));
    if (events.length > 3000) events.removeRange(0, events.length - 3000);
  }

  // --- Memories ------------------------------------------------------------

  List<ShortTermMemory> shortTermAt([DateTime? now]) => distillShortTerm(
    events: events,
    thoughts: thoughts,
    now: now ?? DateTime.now(),
  );

  /// A prompt block with the memories worth recalling for [use] (`chat` or
  /// `thought`), most relevant to [query] first. Recall counts are audit
  /// data only; they never raise a memory's confidence.
  String memoryContext({required String use, String query = ''}) {
    final now = DateTime.now();
    final recalled = recallLongTerm(longTerm, use: use, query: query, now: now);
    for (final m in recalled) {
      m
        ..recallCount += 1
        ..lastRecalledAt = now;
    }
    if (recalled.isNotEmpty) _scheduleSave();
    final short = shortTermAt(now);
    return [
      if (recalled.isNotEmpty) '长期记忆（跨多天的规律）：',
      for (final m in recalled) '- ${m.title}：${m.content}',
      if (short.isNotEmpty) '短期记忆（最近的情况）：',
      for (final s in short) '- ${s.text}',
    ].join('\n');
  }

  void setDecision(String key, String decision) {
    final i = longTerm.indexWhere((m) => m.key == key);
    if (i < 0) return;
    longTerm[i] = longTerm[i].copyWith(userDecision: decision);
    _changed();
  }

  void deleteLongTerm(String key) {
    // Kept as "incorrect" so the analysis does not propose it again.
    setDecision(key, 'incorrect');
  }

  String _signature() {
    final last = events.isEmpty ? 0 : events.last.id;
    final decisions = [
      for (final m in longTerm)
        if (m.userDecision.isNotEmpty) '${m.key}=${m.userDecision}',
    ]..sort();
    return '$longTermSchemaVersion|$last|${events.length}|${decisions.join(',')}';
  }

  /// Runs the DeepSeek analysis when the data changed since the last run
  /// (or always with [force]). [automatic] runs respect the DeepSeek budget
  /// and throttle; the owner's own request does not. Returns false when no
  /// API key is set.
  Future<bool> analyzeLongTerm({
    bool force = false,
    bool automatic = false,
  }) async {
    if (analyzing) return true;
    final apiKey = await _keys.read();
    if (apiKey == null) return false;
    final signature = _signature();
    if (!force && signature == _analysisSignature) return true;
    final trigger = automatic ? '每日自动整理（${events.length} 件事）' : '主人点了「现在整理」';
    final budget = DeepSeekBudget.shared;
    if (automatic) {
      final blocked = await budget.blockReason();
      if (blocked != null) {
        // Logged at most hourly, so app switches do not flood the log.
        final last = _lastBlockedAt;
        if (last != null &&
            DateTime.now().difference(last) < const Duration(hours: 1)) {
          return true;
        }
        _lastBlockedAt = DateTime.now();
        await budget.record(
          kind: 'deep_memory',
          status: 'blocked',
          trigger: trigger,
          result: blocked,
        );
        return true;
      }
    }
    analyzing = true;
    analysisError = null;
    notifyListeners();
    final clock = Stopwatch()..start();
    try {
      final result = await LongTermAnalyzer().analyze(
        apiKey: apiKey,
        events: events.length > 400
            ? events.sublist(events.length - 400)
            : events,
        existing: longTerm,
        personality: personality.describe(),
      );
      final merged = LongTermAnalyzer.merge(longTerm, result.memories);
      longTerm
        ..clear()
        ..addAll(merged);
      _analysisSignature = signature;
      lastAnalysisAt = DateTime.now();
      final active = result.memories.where((m) => m.status == 'active');
      await budget.record(
        kind: 'deep_memory',
        status: 'ok',
        trigger: trigger,
        result:
            '得到 ${result.memories.length} 条结论，生效 ${active.length} 条'
            '${active.isEmpty ? '' : '：${active.map((m) => m.title).join('；')}'}',
        promptTokens: result.promptTokens,
        completionTokens: result.completionTokens,
        durationMs: clock.elapsedMilliseconds,
      );
    } catch (e) {
      analysisError = DeepSeekService.describeError(e);
      await budget.record(
        kind: 'deep_memory',
        status: 'failed',
        trigger: trigger,
        result: analysisError!,
        durationMs: clock.elapsedMilliseconds,
      );
    } finally {
      analyzing = false;
      _changed();
    }
    return true;
  }

  /// At most once a day, and only with enough new events.
  Future<void> maybeAutoAnalyze() async {
    final last = lastAnalysisAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(hours: 24)) {
      return;
    }
    if (events.length < 10) return;
    await analyzeLongTerm(automatic: true);
  }

  // --- Saving --------------------------------------------------------------

  void _changed() {
    notifyListeners();
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _saveNow);
  }

  Future<void> flush() => _saveNow();

  Future<void> _saveNow() async {
    _saveTimer?.cancel();
    final file = _file;
    if (file == null) return;
    try {
      // Write then rename, so a crash never leaves half a file.
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(toJson()), flush: true);
      await temp.rename(file.path);
    } catch (e) {
      debugPrint('MindStore: could not save memory: $e');
    }
  }
}

/// Shorthand used in the UI.
String describeAgo(DateTime time) => ago(time, DateTime.now());
