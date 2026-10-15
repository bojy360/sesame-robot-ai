import 'dart:math' as math;

import 'package:flutter_sesame/brain/mind_state.dart';
import 'package:flutter_sesame/brain/urge.dart';
import 'package:flutter_sesame/cloud/deepseek_budget.dart';
import 'package:flutter_sesame/data/app_database.dart';
import 'package:flutter_sesame/memory/memory_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 9, 29, 20);

  /// Seconds until the urge fires when nothing happens.
  double secondsToFire(MindState state, {int seed = 1}) {
    final urge = ThinkingUrge(random: math.Random(seed))..value = 0;
    var t = 0.0;
    while (t < 3600) {
      final at = now.add(Duration(milliseconds: (t * 1000).round()));
      urge.grow(2, state, at);
      if (urge.shouldFire(2, state, at)) return t;
      t += 2;
    }
    return t;
  }

  test('an idle robot thinks every few minutes, not every minute', () {
    final calm = MindState(boredom: 0.2, social: 0.3, curiosity: 0.4);
    final t = secondsToFire(calm);
    expect(t, greaterThan(180));
    expect(t, lessThan(900));
  });

  test('boredom and missing the owner make it think sooner', () {
    final calm = MindState(boredom: 0.2, social: 0.3, curiosity: 0.4);
    final restless = MindState(boredom: 0.95, social: 0.95, curiosity: 0.9);
    expect(secondsToFire(restless), lessThan(secondsToFire(calm)));
  });

  test('a sleepy robot hardly thinks', () {
    final sleepy = MindState(energy: 0.1, boredom: 0.2, social: 0.3);
    expect(secondsToFire(sleepy), greaterThan(1200));
  });

  test('repeated events of the same kind surprise less (habituation)', () {
    final urge = ThinkingUrge();
    final before = urge.value;
    urge.onEvent(EventKind.poke, '戳', now);
    final first = urge.value - before;
    final mid = urge.value;
    urge.onEvent(EventKind.poke, '戳', now.add(const Duration(seconds: 5)));
    expect(urge.value - mid, lessThan(first));
  });

  test('a big surprise makes a thought likely right away', () {
    final urge = ThinkingUrge(random: math.Random(3))..value = 0.1;
    final state = MindState();
    urge.onEvent(EventKind.absence, '主人回来了', now);
    var fired = false;
    for (var i = 0; i < 5 && !fired; i++) {
      fired = urge.shouldFire(2, state, now.add(Duration(seconds: 2 * i)));
    }
    expect(fired, isTrue);
  });

  test('after a thought there is a refractory period, and 先不想了 slows down', () {
    final state = MindState(boredom: 0.9, social: 0.9);
    final urge = ThinkingUrge(random: math.Random(1))..fired(now, next: '先不想了');
    urge.value = 5;
    expect(
      urge.shouldFire(2, state, now.add(const Duration(seconds: 5))),
      isFalse,
    );
    final slow = ThinkingUrge()..fired(now, next: '先不想了');
    final normal = ThinkingUrge()..fired(now);
    slow.grow(60, state, now.add(const Duration(seconds: 30)));
    normal.grow(60, state, now.add(const Duration(seconds: 30)));
    expect(slow.value, lessThan(normal.value));
  });

  test('describe lists the biggest sources first', () {
    final urge = ThinkingUrge()
      ..onEvent(EventKind.poke, '主人戳了戳我', now)
      ..grow(10, MindState(boredom: 0.9), now);
    expect(urge.describe(), startsWith('主人戳了戳我'));
  });

  group('DeepSeek budget', () {
    test(
      'counts billed calls and blocks automatic ones when used up',
      () async {
        final budget = DeepSeekBudget.shared;
        await budget.setDailyLimit(2);
        await budget.setMinGapMinutes(0);
        expect(await budget.blockReason(), isNull);
        await budget.record(
          kind: 'deep_chat',
          status: 'ok',
          trigger: 't',
          promptTokens: 10,
          completionTokens: 5,
        );
        await budget.record(
          kind: 'deep_memory',
          status: 'blocked',
          trigger: 't',
        );
        expect(budget.usedToday, 1);
        expect(budget.tokensToday, 15);
        await budget.record(
          kind: 'deep_memory',
          status: 'failed',
          trigger: 't',
        );
        expect(await budget.blockReason(), contains('用完'));
        await budget.setDailyLimit(DeepSeekBudget.unlimited);
        expect(budget.isUnlimited, isTrue);
        expect(await budget.blockReason(), isNull);
        await budget.setMinGapMinutes(10);
        expect(await budget.blockReason(), contains('分钟'));
        await budget.setMinGapMinutes(0);
        await budget.setDailyLimit(-5);
        expect(budget.dailyLimit, DeepSeekBudget.unlimited);
        await budget.setDailyLimit(10);
        await budget.setMinGapMinutes(10);
        expect(await budget.blockReason(), contains('分钟'));
      },
    );

    test('run log pages newest first', () async {
      final db = AppDatabase.shared;
      for (var i = 0; i < 25; i++) {
        await db.insertRun(
          BrainRun(time: now, kind: 'think', status: 'ok', result: '$i'),
        );
      }
      final first = await db.runs(limit: 20);
      expect(first, hasLength(20));
      expect(first.first.id! > first.last.id!, isTrue);
      final next = await db.runs(limit: 20, beforeId: first.last.id);
      expect(next.first.id, lessThan(first.last.id!));
    });
  });
}
