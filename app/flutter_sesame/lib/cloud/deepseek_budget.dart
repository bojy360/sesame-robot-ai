import 'package:flutter/foundation.dart';

import '../data/app_database.dart';

/// The DeepSeek master switch, the daily budget and throttle for DeepSeek
/// calls, and the record of every call (in the brain's run log).
///
/// While [enabled] is off nothing calls DeepSeek, automatic or not;
/// [DeepSeekService] refuses every request as a last line of defence.
///
/// Every call counts towards today's usage. Automatic calls (the brain's
/// own, e.g. tidying long-term memory) are refused when the budget is used
/// up or the last call was too recent; calls the owner makes directly
/// (chatting, "现在整理") are never refused, only counted.
class DeepSeekBudget extends ChangeNotifier {
  DeepSeekBudget._(this._db);

  static final shared = DeepSeekBudget._(AppDatabase.shared);

  static const defaultDailyLimit = 20;

  /// [dailyLimit] value for no daily limit (the gap still applies).
  static const unlimited = 0;
  static const defaultMinGapMinutes = 10;

  final AppDatabase _db;
  Future<void>? _loading;

  /// Master switch; on by default.
  bool enabled = true;

  int dailyLimit = defaultDailyLimit;

  bool get isUnlimited => dailyLimit == unlimited;
  int minGapMinutes = defaultMinGapMinutes;

  /// Billed calls and their tokens today.
  int usedToday = 0;
  int tokensToday = 0;
  DateTime? lastCallAt;

  Future<void> load() => _loading ??= _refresh(withSettings: true);

  Future<void> _refresh({bool withSettings = false}) async {
    if (withSettings) {
      enabled = await _db.setting('deepseek_enabled') != '0';
      dailyLimit =
          int.tryParse(await _db.setting('deepseek_daily_limit') ?? '') ??
          defaultDailyLimit;
      minGapMinutes =
          int.tryParse(await _db.setting('deepseek_min_gap') ?? '') ??
          defaultMinGapMinutes;
    }
    final now = DateTime.now();
    final today = await _db.runsSince(DateTime(now.year, now.month, now.day));
    final billed = [
      for (final r in today)
        if (r.billed) r,
    ];
    usedToday = billed.length;
    tokensToday = billed.fold(
      0,
      (sum, r) => sum + r.promptTokens + r.completionTokens,
    );
    lastCallAt = billed.isEmpty ? null : billed.last.time;
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    await _db.setSetting('deepseek_enabled', value ? '1' : '0');
    notifyListeners();
  }

  /// Whether DeepSeek may be called at all.
  Future<bool> isEnabled() async {
    await load();
    return enabled;
  }

  Future<void> setDailyLimit(int value) async {
    dailyLimit = value <= unlimited ? unlimited : value.clamp(1, 200);
    await _db.setSetting('deepseek_daily_limit', '$dailyLimit');
    notifyListeners();
  }

  Future<void> setMinGapMinutes(int value) async {
    minGapMinutes = value.clamp(0, 120);
    await _db.setSetting('deepseek_min_gap', '$minGapMinutes');
    notifyListeners();
  }

  /// Why an automatic call may not run now, or null when it may.
  Future<String?> blockReason() async {
    await load();
    await _refresh();
    if (!isUnlimited && usedToday >= dailyLimit) {
      return '今天的 $dailyLimit 次预算已用完';
    }
    final last = lastCallAt;
    if (last != null && minGapMinutes > 0) {
      final wait = last
          .add(Duration(minutes: minGapMinutes))
          .difference(DateTime.now());
      if (wait > Duration.zero) {
        return '距上次调用不到 $minGapMinutes 分钟（还要等 ${wait.inMinutes + 1} 分钟）';
      }
    }
    return null;
  }

  /// Records one DeepSeek call (or a refused one, with status `blocked`).
  Future<void> record({
    required String kind,
    required String status,
    required String trigger,
    String result = '',
    int promptTokens = 0,
    int completionTokens = 0,
    int? durationMs,
  }) async {
    await _db.insertRun(
      BrainRun(
        time: DateTime.now(),
        kind: kind,
        status: status,
        trigger: trigger,
        result: result.length > 200 ? '${result.substring(0, 200)}…' : result,
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        durationMs: durationMs,
      ),
    );
    await _refresh();
  }
}
