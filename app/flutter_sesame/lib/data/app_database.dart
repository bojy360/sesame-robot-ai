import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// One run of the robot's brain: a local thought, or a DeepSeek call.
class BrainRun {
  BrainRun({
    this.id,
    required this.time,
    required this.kind,
    required this.status,
    this.trigger = '',
    this.result = '',
    this.mood,
    this.desire,
    this.next,
    this.durationMs,
    this.promptTokens = 0,
    this.completionTokens = 0,
  });

  /// Kinds of run; the `deep_` ones call DeepSeek and count against the
  /// daily budget.
  static const kinds = <String, String>{
    'think': '本地思考',
    'motion': '自主动作',
    'deep_chat': 'DeepSeek 对话',
    'deep_agent': 'DeepSeek 助手',
    'skill_call': '对外 Skill',
    'deep_memory': 'DeepSeek 整理记忆',
    'deep_inspire': 'DeepSeek 灵感',
    'deep_vision': 'DeepSeek 看图',
    'deep_sketch': 'DeepSeek 认画',
    'deep_doodle': 'DeepSeek 画画',
    'deep_app': 'DeepSeek 做应用',
    'deep_house': 'DeepSeek 建小屋',
  };

  static const statuses = <String, String>{
    'ok': '完成',
    'repeat': '重复',
    'empty': '无内容',
    'failed': '失败',
    'blocked': '预算拦截',
    'cancelled': '已停止',
    'expired': '已放弃',
  };

  final int? id;
  final DateTime time;
  final String kind;
  final String status;

  /// Why it ran (the urge's sources, or who asked).
  final String trigger;

  /// The thought, reply or summary.
  final String result;
  final String? mood;
  final String? desire;

  /// The model's wish for when to think next.
  final String? next;
  final int? durationMs;
  final int promptTokens;
  final int completionTokens;

  bool get isDeep => kind.startsWith('deep_');

  /// Whether DeepSeek was actually called (and billed).
  bool get billed => isDeep && status != 'blocked';

  Map<String, Object?> toRow() => {
    'id': ?id,
    'time': time.millisecondsSinceEpoch,
    'kind': kind,
    'status': status,
    'trigger': trigger,
    'result': result,
    'mood': mood,
    'desire': desire,
    'next': next,
    'duration_ms': durationMs,
    'prompt_tokens': promptTokens,
    'completion_tokens': completionTokens,
  };

  static BrainRun fromRow(Map<String, Object?> row) => BrainRun(
    id: row['id'] as int?,
    time: DateTime.fromMillisecondsSinceEpoch(row['time']! as int),
    kind: row['kind']! as String,
    status: row['status']! as String,
    trigger: row['trigger'] as String? ?? '',
    result: row['result'] as String? ?? '',
    mood: row['mood'] as String?,
    desire: row['desire'] as String?,
    next: row['next'] as String?,
    durationMs: row['duration_ms'] as int?,
    promptTokens: row['prompt_tokens'] as int? ?? 0,
    completionTokens: row['completion_tokens'] as int? ?? 0,
  );
}

/// The app's SQLite database: the brain's run log and settings. Falls back
/// to memory when SQLite is unavailable (widget tests), so callers never
/// have to care.
class AppDatabase extends ChangeNotifier {
  AppDatabase._();

  static final shared = AppDatabase._();

  /// Runs older than this are deleted.
  static const keepDays = 90;

  Database? _db;
  Future<void>? _opening;
  final _memoryRuns = <BrainRun>[];
  final _memorySettings = <String, String>{};
  int _memoryId = 0;

  Future<void> open() => _opening ??= _open();

  Future<void> _open() async {
    try {
      _db = await openDatabase(
        '${await getDatabasesPath()}/sesame.db',
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE brain_runs (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              time INTEGER NOT NULL,
              kind TEXT NOT NULL,
              status TEXT NOT NULL,
              trigger TEXT NOT NULL DEFAULT '',
              result TEXT NOT NULL DEFAULT '',
              mood TEXT,
              desire TEXT,
              next TEXT,
              duration_ms INTEGER,
              prompt_tokens INTEGER NOT NULL DEFAULT 0,
              completion_tokens INTEGER NOT NULL DEFAULT 0
            )''');
          await db.execute('CREATE INDEX brain_runs_time ON brain_runs(time)');
          await db.execute(
            'CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        },
      );
      final cutoff = DateTime.now()
          .subtract(const Duration(days: keepDays))
          .millisecondsSinceEpoch;
      await _db!.delete('brain_runs', where: 'time < ?', whereArgs: [cutoff]);
    } catch (e) {
      debugPrint('AppDatabase: SQLite unavailable, using memory: $e');
      _db = null;
    }
  }

  Future<BrainRun> insertRun(BrainRun run) async {
    await open();
    final db = _db;
    BrainRun saved;
    if (db == null) {
      saved = BrainRun.fromRow({...run.toRow(), 'id': ++_memoryId});
      _memoryRuns.add(saved);
    } else {
      final id = await db.insert('brain_runs', run.toRow());
      saved = BrainRun.fromRow({...run.toRow(), 'id': id});
    }
    notifyListeners();
    return saved;
  }

  /// Newest first; pass the last id seen as [beforeId] for the next page.
  Future<List<BrainRun>> runs({int limit = 20, int? beforeId}) async {
    await open();
    final db = _db;
    if (db == null) {
      return _memoryRuns.reversed
          .where((r) => beforeId == null || r.id! < beforeId)
          .take(limit)
          .toList();
    }
    final rows = await db.query(
      'brain_runs',
      where: beforeId == null ? null : 'id < ?',
      whereArgs: beforeId == null ? null : [beforeId],
      orderBy: 'id DESC',
      limit: limit,
    );
    return rows.map(BrainRun.fromRow).toList();
  }

  /// Runs since [since], oldest first.
  Future<List<BrainRun>> runsSince(DateTime since) async {
    await open();
    final db = _db;
    if (db == null) {
      return [
        for (final r in _memoryRuns)
          if (!r.time.isBefore(since)) r,
      ];
    }
    final rows = await db.query(
      'brain_runs',
      where: 'time >= ?',
      whereArgs: [since.millisecondsSinceEpoch],
      orderBy: 'id ASC',
    );
    return rows.map(BrainRun.fromRow).toList();
  }

  Future<List<BrainRun>> allRuns() => runsSince(DateTime(2000));

  /// Replaces the whole run log (restoring a backup).
  Future<void> replaceRuns(List<BrainRun> runs) async {
    await open();
    final db = _db;
    if (db == null) {
      _memoryRuns
        ..clear()
        ..addAll(runs);
    } else {
      await db.transaction((txn) async {
        await txn.delete('brain_runs');
        final batch = txn.batch();
        for (final run in runs) {
          batch.insert('brain_runs', run.toRow());
        }
        await batch.commit(noResult: true);
      });
    }
    notifyListeners();
  }

  Future<String?> setting(String key) async {
    await open();
    final db = _db;
    if (db == null) return _memorySettings[key];
    final rows = await db.query('settings', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String value) async {
    await open();
    final db = _db;
    if (db == null) {
      _memorySettings[key] = value;
      return;
    }
    await db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
