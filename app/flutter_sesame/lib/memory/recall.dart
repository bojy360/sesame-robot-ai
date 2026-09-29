import 'dart:math' as math;

import 'memory_models.dart';

/// Picks the long-term memories most worth mentioning for [use], scored
/// like flutter_fit: overlap with [query], confidence, importance, recency
/// (60-day half-life) and a small bonus for memories the owner confirmed;
/// near-duplicates are skipped. Only usable memories are considered.
List<LongTermMemory> recallLongTerm(
  List<LongTermMemory> memories, {
  required String use,
  String query = '',
  int limit = 6,
  DateTime? now,
}) {
  final at = now ?? DateTime.now();
  final queryGrams = _grams(query);
  final scored = [
    for (final m in memories)
      if (m.usableAt(at) && m.uses.contains(use))
        (memory: m, score: _score(m, queryGrams, at)),
  ]..sort((a, b) => b.score.compareTo(a.score));
  final picked = <LongTermMemory>[];
  for (final candidate in scored) {
    if (picked.length >= limit) break;
    final grams = _grams(
      '${candidate.memory.title}${candidate.memory.content}',
    );
    final duplicate = picked.any(
      (p) => _similarity(grams, _grams('${p.title}${p.content}')) > 0.6,
    );
    if (!duplicate) picked.add(candidate.memory);
  }
  return picked;
}

double _score(LongTermMemory m, Set<String> query, DateTime now) {
  final relevance = query.isEmpty
      ? 0.0
      : _grams('${m.title}${m.content}').intersection(query).length /
            math.max(1, query.length);
  final ageDays = now.difference(m.updatedAt).inHours / 24;
  final recency = math.pow(0.5, ageDays / 60).toDouble();
  return 0.35 * relevance.clamp(0, 1) +
      0.25 * m.confidence +
      0.15 * (m.importance / 3) +
      0.15 * recency +
      (m.userDecision == 'confirmed' ? 0.1 : 0);
}

Set<String> _grams(String text) {
  final chars = text.replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');
  return {for (var i = 0; i + 1 < chars.length; i++) chars.substring(i, i + 2)};
}

double _similarity(Set<String> a, Set<String> b) {
  final union = a.union(b).length;
  return union == 0 ? 0 : a.intersection(b).length / union;
}
