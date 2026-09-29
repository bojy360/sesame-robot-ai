import 'package:flutter_sesame/memory/long_term.dart';
import 'package:flutter_sesame/memory/mind_store.dart';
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

  group('personality settlement', () {
    final day = DateTime(2026, 9, 28);
    List<MindEvent> events(Map<EventKind, int> counts, {DateTime? on}) => [
      for (final MapEntry(:key, :value) in counts.entries)
        for (var i = 0; i < value; i++)
          event(key, (on ?? day).add(Duration(hours: 10, minutes: i))),
    ];
    PersonalityDay settle(List<MindEvent> list, [Personality? p]) => settleDay(
      dayKey(day),
      DayStats.of(day, list, const []),
      p ?? Personality(),
    );

    test('a day without the owner: more independent, huffy and jumpy', () {
      final result = settle(const []);
      expect(result.deltas['clingy'], lessThan(0));
      expect(result.deltas['proud'], greaterThan(0));
      expect(result.deltas['timid'], greaterThan(0));
      expect(result.deltas['lively'], lessThan(0));
      expect(result.deltas['naughty'], lessThan(0));
      expect(result.reasons['clingy'], contains('一整天没来看它'));
    });

    test('a day of play: clingier, less huffy, bolder, livelier', () {
      final result = settle(
        events({
          EventKind.visit: 2,
          EventKind.chat: 3,
          EventKind.command: 4,
          EventKind.poke: 3,
        }),
      );
      expect(result.deltas['clingy'], greaterThan(0));
      expect(result.deltas['proud'], lessThan(0));
      expect(result.deltas['timid'], lessThan(0));
      expect(result.deltas['lively'], greaterThan(0));
      expect(result.deltas['naughty'], greaterThan(0));
    });

    test('changes are capped per day and untouched traits drift back', () {
      final result = settle(events({EventKind.command: 50}));
      for (final delta in result.deltas.values) {
        expect(delta.abs(), lessThanOrEqualTo(Personality.dailyLimit + 1e-9));
      }
      final drifted = Personality({'proud': 0.8});
      final back = settle(
        events({EventKind.visit: 1, EventKind.command: 1}),
        drifted,
      );
      expect(back.deltas['proud'], closeTo(-Personality.regression, 1e-9));
    });

    test('new kinds of event feed curiosity; the same old day dulls it', () {
      final older = events({
        EventKind.visit: 1,
      }, on: day.subtract(const Duration(days: 2)));
      final fresh = settleDay(
        dayKey(day),
        DayStats.of(day, [
          ...older,
          ...events({EventKind.visit: 1, EventKind.chat: 1}),
        ], const []),
        Personality(),
      );
      expect(fresh.deltas['curious'], greaterThan(0));
      final dull = settleDay(
        dayKey(day),
        DayStats.of(day, [
          ...older,
          ...events({EventKind.visit: 1}),
        ], const []),
        Personality(),
      );
      expect(dull.deltas['curious'], lessThan(0));
    });

    test('applied days are kept with reasons and survive a round trip', () {
      final personality = Personality();
      final before = personality['clingy'];
      personality.apply(settle(const []));
      expect(personality['clingy'], lessThan(before));
      expect(personality.lastSettled, dayKey(day));
      final restored = Personality.fromJson(personality.toJson());
      expect(restored['clingy'], personality['clingy']);
      expect(restored.history.single.reasons['clingy'], isNotEmpty);
      expect(restored.recentChange()['clingy'], lessThan(0));
    });
  });

  test('concerns expire and inspirations round-trip', () {
    final store = MindStore.shared;
    store.setConcern('验证主人晚上来得多', now);
    expect(store.activeConcern(now.add(const Duration(hours: 1))), '验证主人晚上来得多');
    expect(store.activeConcern(now.add(const Duration(hours: 4))), isNull);
    store.addInspirations([
      Inspiration(topic: '推理', seed: '主人为什么总在晚上来？'),
      Inspiration(topic: '实验', seed: '试试三条腿站稳'),
    ], now);
    store.markInspirationUsed(store.unusedInspirations.first);
    expect(store.unusedInspirations, hasLength(1));
    final json = store.toJson();
    expect((json['inspirations'] as List).length, 2);
    expect(json['concern'], '验证主人晚上来得多');
  });
}
