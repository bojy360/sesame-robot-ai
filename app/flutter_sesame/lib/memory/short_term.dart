import '../brain/mind_state.dart' show ago, moodFaces, span;
import 'memory_models.dart';

/// Short-term memories derived from events and thoughts by fixed local
/// rules: no model call, same input gives the same memories. Each has a
/// start and an expiry; expired ones are simply not produced.
///
/// They only restate what happened (and when); they do not guess why.
List<ShortTermMemory> distillShortTerm({
  required List<MindEvent> events,
  required List<Thought> thoughts,
  required DateTime now,
}) {
  final result = <ShortTermMemory>[];
  final today = DateTime(now.year, now.month, now.day);
  final endOfDay = today.add(const Duration(days: 1));
  List<MindEvent> within(Duration window, [Set<EventKind>? kinds]) => [
    for (final e in events)
      if (now.difference(e.time) <= window &&
          !e.time.isAfter(now) &&
          (kinds == null || kinds.contains(e.kind)))
        e,
  ];

  void add(
    String key,
    String category,
    String text,
    DateTime start,
    Duration life,
  ) {
    final memory = ShortTermMemory(
      key: key,
      category: category,
      text: text,
      startsAt: start,
      expiresAt: start.add(life),
    );
    if (memory.isActiveAt(now)) result.add(memory);
  }

  const interaction = {
    EventKind.chat,
    EventKind.face,
    EventKind.command,
    EventKind.poke,
    EventKind.servo,
  };

  // Played together: several interactions within half an hour.
  final recentPlay = within(const Duration(minutes: 30), interaction);
  if (recentPlay.length >= 3) {
    add(
      'company',
      '陪伴',
      '主人刚陪我玩了一会儿（半小时内互动了 ${recentPlay.length} 次）',
      recentPlay.last.time,
      const Duration(hours: 2),
    );
  }

  // Back after a long time away.
  final absences = within(const Duration(hours: 6), {EventKind.absence});
  if (absences.isNotEmpty) {
    final last = absences.last;
    add(
      'reunion',
      '陪伴',
      '${ago(last.time, now)}主人才回来：${last.text}',
      last.time,
      const Duration(hours: 3),
    );
  }

  // Latest command.
  final commands = within(const Duration(hours: 1), {EventKind.command});
  if (commands.isNotEmpty) {
    add(
      'command',
      '互动',
      '${ago(commands.last.time, now)}，${commands.last.text}',
      commands.last.time,
      const Duration(hours: 1),
    );
  }

  // What the owner said lately (at most two).
  final chats = within(const Duration(hours: 6), {EventKind.chat});
  for (final (i, chat) in chats.reversed.take(2).indexed) {
    add(
      'chat_$i',
      '对话',
      '${ago(chat.time, now)}，${chat.text}',
      chat.time,
      const Duration(hours: 6),
    );
  }

  // Poked today.
  final pokes = [
    for (final e in events)
      if (e.kind == EventKind.poke && !e.time.isBefore(today)) e,
  ];
  if (pokes.length >= 2) {
    add(
      'pokes',
      '互动',
      '今天被主人戳了 ${pokes.length} 次脑袋',
      pokes.first.time,
      endOfDay.difference(pokes.first.time),
    );
  }

  // Visits today.
  final visits = [
    for (final e in events)
      if ((e.kind == EventKind.visit || e.kind == EventKind.absence) &&
          !e.time.isBefore(today))
        e,
  ];
  if (visits.length >= 2) {
    add(
      'visits',
      '日常',
      '今天主人来看了我 ${visits.length} 次',
      visits.first.time,
      endOfDay.difference(visits.first.time),
    );
  }

  // What the eyes noticed lately (at most two).
  final sights = within(const Duration(minutes: 30), {EventKind.sight});
  for (final (i, sight) in sights.reversed.take(2).indexed) {
    add(
      'sight_$i',
      '看见',
      '${ago(sight.time, now)}，${sight.text}',
      sight.time,
      const Duration(minutes: 30),
    );
  }

  // Body link changes.
  final body = within(const Duration(minutes: 30), {EventKind.body});
  if (body.isNotEmpty) {
    add(
      'body',
      '身体',
      '${ago(body.last.time, now)}，${body.last.text}',
      body.last.time,
      const Duration(minutes: 30),
    );
  }

  // A run of low moods.
  final recentThoughts = [
    for (final t in thoughts)
      if (now.difference(t.time) <= const Duration(hours: 1)) t,
  ];
  final lastThree = recentThoughts.length >= 3
      ? recentThoughts.sublist(recentThoughts.length - 3)
      : const <Thought>[];
  if (lastThree.isNotEmpty &&
      lastThree.every((t) => (moodFaces[t.mood]?.valence ?? 0) < 0)) {
    add(
      'low_mood',
      '情绪',
      '最近连着几次心情都不太好（${lastThree.map((t) => moodFaces[t.mood]?.label ?? t.mood).join('、')}）',
      lastThree.first.time,
      const Duration(hours: 1),
    );
  }

  // Alone for a long while (the app open, nobody interacting).
  final lastInteraction = [
    for (final e in events)
      if (interaction.contains(e.kind)) e,
  ].lastOrNull;
  if (lastInteraction != null) {
    final quiet = now.difference(lastInteraction.time);
    if (quiet >= const Duration(minutes: 20) &&
        quiet <= const Duration(hours: 12)) {
      add(
        'quiet',
        '陪伴',
        '已经 ${span(quiet)}没人和我互动了',
        lastInteraction.time.add(const Duration(minutes: 20)),
        const Duration(hours: 12),
      );
    }
  }

  return result;
}
