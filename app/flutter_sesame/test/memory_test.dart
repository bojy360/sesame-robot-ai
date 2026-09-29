import 'package:flutter_sesame/memory/long_term.dart';
import 'package:flutter_sesame/memory/memory_models.dart';
import 'package:flutter_sesame/memory/personality.dart';
import 'package:flutter_sesame/memory/recall.dart';
import 'package:flutter_sesame/memory/short_term.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 9, 29, 20, 0);
  var id = 0;
  MindEvent event(EventKind kind, DateTime time, [String text = '']) =>
      MindEvent(id: ++id, time: time, kind: kind, text: text);

  group('short-term memories', () {
    test('several interactions in half an hour become "played together"', () {
      final events = [
        for (var i = 0; i < 3; i++)
          event(EventKind.poke, now.subtract(Duration(minutes: 10 - i))),
      ];
      final memories = distillShortTerm(
        events: events,
        thoughts: const [],
        now: now,
      );
      expect(memories.map((m) => m.key), contains('company'));
      expect(memories.map((m) => m.key), contains('pokes'));
    });

    test('expired memories are not produced', () {
      final events = [
        event(
          EventKind.command,
          now.subtract(const Duration(hours: 2)),
          '主人让我跳舞',
        ),
      ];
      final memories = distillShortTerm(
        events: events,
        thoughts: const [],
        now: now,
      );
      expect(memories.where((m) => m.key == 'command'), isEmpty);
    });
  });

  group('long-term admission', () {
    test('needs three events on two days and something besides chat', () {
      final monday = DateTime(2026, 9, 28, 21);
      final events = [
        event(EventKind.visit, monday),
        event(EventKind.visit, monday.add(const Duration(minutes: 30))),
        event(EventKind.visit, now),
      ];
      final memories = LongTermAnalyzer.merge(const [], [
        LongTermMemory(
          key: 'habit:evening_visit',
          type: 'habit',
          title: '主人常在晚上来看我',
          content: '晚上可以等主人',
          confidence: memoryConfidence(support: 3, dates: 2, counter: 0),
          importance: 2,
          status: 'active',
          evidence: [for (final e in events) '事件#${e.id}'],
        ),
      ]);
      expect(memories.single.status, 'active');
      expect(
        memoryConfidence(support: 3, dates: 2, counter: 0),
        closeTo(0.81, 1e-9),
      );
      expect(memoryConfidence(support: 1, dates: 1, counter: 3), 0.2);
    });

    test('merge keeps user decisions and archives dropped memories', () {
      LongTermMemory memory(String key, {String decision = ''}) =>
          LongTermMemory(
            key: key,
            type: 'fact',
            title: key,
            content: key,
            confidence: 0.8,
            importance: 2,
            status: 'active',
            userDecision: decision,
          );
      final merged = LongTermAnalyzer.merge(
        [
          memory('a', decision: 'confirmed'),
          memory('b'),
          memory('c', decision: 'disabled'),
        ],
        [memory('a')],
      );
      final byKey = {for (final m in merged) m.key: m};
      expect(byKey['a']!.userDecision, 'confirmed');
      expect(byKey['b']!.status, 'archived');
      expect(byKey['c']!.status, 'active');
      expect(byKey['c']!.usableAt(now), isFalse);
    });
  });

  test('recall only returns usable memories for the use', () {
    final memories = [
      LongTermMemory(
        key: 'a',
        type: 'preference',
        title: '主人喜欢看我跳舞',
        content: '想讨主人开心时跳舞',
        confidence: 0.8,
        importance: 3,
        status: 'active',
        updatedAt: now,
      ),
      LongTermMemory(
        key: 'b',
        type: 'fact',
        title: '候选',
        content: '证据不足',
        confidence: 0.4,
        importance: 1,
        status: 'candidate',
        updatedAt: now,
      ),
      LongTermMemory(
        key: 'c',
        type: 'fact',
        title: '只用于聊天',
        content: '聊天',
        confidence: 0.9,
        importance: 3,
        status: 'active',
        uses: const ['chat'],
        updatedAt: now,
      ),
    ];
    final recalled = recallLongTerm(
      memories,
      use: 'thought',
      query: '跳舞',
      now: now,
    );
    expect(recalled.map((m) => m.key), ['a']);
  });

  test('personality changes at most 4% per trait per day', () {
    final personality = Personality();
    final before = personality['naughty'];
    for (var i = 0; i < 100; i++) {
      personality.nudge({'naughty': 0.01}, now);
    }
    expect(
      personality['naughty'],
      closeTo(before + Personality.dailyLimit, 1e-9),
    );
    personality.nudge({'naughty': 0.01}, now.add(const Duration(days: 1)));
    expect(
      personality['naughty'],
      closeTo(before + Personality.dailyLimit + 0.01, 1e-9),
    );
    final restored = Personality.fromJson(personality.toJson());
    expect(restored['naughty'], personality['naughty']);
  });
}
