import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../brain/doodle.dart';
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

  /// What the robot is currently preoccupied with (its own words), and
  /// since when; forgotten after [concernLifetime].
  String? concern;
  DateTime? concernSince;
  static const concernLifetime = Duration(hours: 3);

  /// Thought seeds written by DeepSeek for the shallow brain to draw on.
  final inspirations = <Inspiration>[];
  DateTime? lastInspirationAt;

  /// The latest picture the robot drew for the owner; it stays on the home
  /// page until the next one.
  Doodle? doodle;

  /// The owner closed [doodle]'s bubble; the next picture shows again.
  bool doodleHidden = false;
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
    concern = json['concern'] as String?;
    concernSince = json['concernSince'] is int
        ? DateTime.fromMillisecondsSinceEpoch(json['concernSince'] as int)
        : null;
    inspirations.clear();
    for (final i in json['inspirations'] as List? ?? const []) {
      if (i is Map<String, dynamic>) inspirations.add(Inspiration.fromJson(i));
    }
    doodle = Doodle.fromJson(json['doodle']);
    doodleHidden = json['doodleHidden'] == true;
    lastInspirationAt = json['lastInspirationAt'] is int
        ? DateTime.fromMillisecondsSinceEpoch(json['lastInspirationAt'] as int)
        : null;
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
    'concern': concern,
    'concernSince': concernSince?.millisecondsSinceEpoch,
    'inspirations': [for (final i in inspirations) i.toJson()],
    'lastInspirationAt': lastInspirationAt?.millisecondsSinceEpoch,
    'doodle': doodle?.toJson(),
    'doodleHidden': doodleHidden,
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

  /// Advances the drives to now, paced by the personality, and settles the
  /// personality for any day that has ended.
  void tick([DateTime? now]) {
    final at = now ?? DateTime.now();
    settlePersonality(at);
    state.advance(
      at,
      clingy: personality['clingy'],
      lively: personality['lively'],
    );
  }

  /// Settles each full day since the last settlement (at most two weeks
  /// back, and never before the robot's first event).
  void settlePersonality(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = dayKey(today.subtract(const Duration(days: 1)));
    if (personality.lastSettled == yesterday || events.isEmpty) return;
    var day = personality.lastSettled.isEmpty
        ? DateTime(
            events.first.time.year,
            events.first.time.month,
            events.first.time.day,
          )
        : DateTime.parse(personality.lastSettled).add(const Duration(days: 1));
    final earliest = today.subtract(const Duration(days: 14));
    if (day.isBefore(earliest)) day = earliest;
    var changed = false;
    while (day.isBefore(today)) {
      personality.apply(
        settleDay(dayKey(day), DayStats.of(day, events, thoughts), personality),
      );
      changed = true;
      day = DateTime(day.year, day.month, day.day + 1);
    }
    if (changed) _changed();
  }

  /// How today would move the personality if it ended now.
  PersonalityDay personalityPreview([DateTime? now]) {
    final at = now ?? DateTime.now();
    return settleDay(
      dayKey(at),
      DayStats.of(at, events, thoughts),
      personality,
    );
  }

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
    _changed();
    return event;
  }

  void addThought(Thought thought) {
    thoughts.add(thought);
    if (thoughts.length > 200) thoughts.removeRange(0, thoughts.length - 200);
    _changed();
  }

  /// The current concern, unless it has been forgotten.
  String? activeConcern([DateTime? now]) {
    final since = concernSince;
    if (concern == null || concern!.isEmpty || since == null) return null;
    if ((now ?? DateTime.now()).difference(since) > concernLifetime) {
      return null;
    }
    return concern;
  }

  /// Sets (or with an empty [text], clears) the concern; the same concern
  /// keeps its start time.
  void setConcern(String? text, DateTime now) {
    final value = text?.trim() ?? '';
    if (value.isEmpty) {
      concern = null;
      concernSince = null;
    } else if (value != concern) {
      concern = value;
      concernSince = now;
    }
    _changed();
  }

  List<Inspiration> get unusedInspirations => [
    for (final i in inspirations)
      if (!i.used) i,
  ];

  void addInspirations(List<Inspiration> fresh, DateTime now) {
    inspirations
      ..removeWhere((i) => i.used)
      ..addAll(fresh);
    if (inspirations.length > 30) {
      inspirations.removeRange(0, inspirations.length - 30);
    }
    lastInspirationAt = now;
    _changed();
  }

  void markInspirationUsed(Inspiration inspiration) {
    inspiration.used = true;
    _changed();
  }

  void setDoodle(Doodle value) {
    doodle = value;
    doodleHidden = false;
    _changed();
  }

  void hideDoodle() {
    doodleHidden = true;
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

  /// A memory came up in a thought (audit only; never raises confidence).
  void noteRecalled(String key, DateTime now) {
    for (final m in longTerm) {
      if (m.key != key) continue;
      m
        ..recallCount += 1
        ..lastRecalledAt = now;
      _scheduleSave();
    }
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
  /// and throttle; the owner's own request does not. Does nothing while
  /// DeepSeek is switched off. Returns false when no API key is set.
  Future<bool> analyzeLongTerm({
    bool force = false,
    bool automatic = false,
  }) async {
    if (analyzing) return true;
    if (!await DeepSeekBudget.shared.isEnabled()) return true;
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
