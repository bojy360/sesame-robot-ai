import 'package:flutter/material.dart';

import '../brain/brain_runs_page.dart';
import '../brain/mind_state.dart';
import '../brain/shallow_brain.dart';
import '../cloud/deepseek_usage_bar.dart';
import '../data/app_database.dart';
import 'mind_store.dart';
import 'personality.dart';
import 'radar_chart.dart';

/// The robot's memory, in three tabs: its state (personality radar, drives,
/// mood), short-term memories and long-term memories.
class MemoryPage extends StatelessWidget {
  const MemoryPage({super.key, this.store, this.brain});

  final MindStore? store;

  /// For the urge to think; the page works without it.
  final ShallowBrain? brain;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? MindStore.shared;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('记忆'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '状态'),
              Tab(text: '短期记忆'),
              Tab(text: '长期记忆'),
            ],
          ),
        ),
        body: ListenableBuilder(
          listenable: Listenable.merge([store, ?brain]),
          builder: (context, _) => TabBarView(
            children: [
              _StateTab(store: store, brain: brain),
              _ShortTermTab(store: store),
              _LongTermTab(store: store),
            ],
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, this.subtitle, required this.child});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(
                subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _StateTab extends StatelessWidget {
  const _StateTab({required this.store, this.brain});

  final MindStore store;
  final ShallowBrain? brain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final state = store.state;
    final personality = store.personality;
    final today = DateTime(now.year, now.month, now.day);
    final todayEvents = store.events.where((e) => !e.time.isBefore(today));
    final todayThoughts = store.thoughts.where((t) => !t.time.isBefore(today));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _Section(
          title: '性格',
          subtitle:
              '按你每天和它相处的方式塑造：每天零点后结算前一天，每项最多 ±4，'
              '没被影响的慢慢回到本来的样子',
          child: Column(
            children: [
              RadarChart(
                labels: [for (final t in Personality.traits) t.label],
                values: [
                  for (final t in Personality.traits) personality[t.key],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                personality.describe(),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              _TraitChanges(
                title: '最近 7 天',
                deltas: personality.recentChange(),
                empty: '还没有结算过，明天就能看到',
                show: personality.history.isNotEmpty,
              ),
              const SizedBox(height: 8),
              _TraitChanges(
                title: '今天（预估）',
                deltas: store.personalityPreview(now).deltas,
                empty: '',
                show: true,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => _showPersonalityHistory(context, store),
                  child: const Text('看每天为什么变'),
                ),
              ),
            ],
          ),
        ),
        _Section(
          title: '此刻',
          subtitle: '随时间自然变化，也会被发生的事和自己的念头影响',
          child: Column(
            children: [
              _Meter(label: '精力', value: state.energy),
              _Meter(label: '无聊', value: state.boredom),
              _Meter(label: '想要陪伴', value: state.social),
              _Meter(label: '好奇心', value: state.curiosity),
              _Meter(label: '心情', value: (state.valence + 1) / 2),
              _Meter(label: '兴奋', value: state.arousal),
              if (brain case final brain?) ...[
                const Divider(height: 20),
                _Meter(
                  label: '思考冲动',
                  value: (brain.urge.value / brain.urgeThreshold).clamp(0, 1),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    !brain.enabled
                        ? '浅脑已关闭'
                        : brain.isThinking
                        ? '正在思考…'
                        : [
                            if (brain.asleep) '睡着了，不太会想事情',
                            if (brain.urge.sources.isNotEmpty)
                              '来自：${brain.urge.describe()}',
                            '满了就很可能会想一次',
                          ].join('；'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              if (brain?.sight?.call() case final sight?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(sight, style: theme.textTheme.bodySmall),
                  ),
                ),
              if (store.activeConcern(now) case final concern?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '惦记的事：$concern（${span(now.difference(store.concernSince!))}）',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'DeepSeek 给的灵感：还剩 ${store.unusedInspirations.length} 条'
                    '${store.lastInspirationAt == null ? '' : '（${ago(store.lastInspirationAt!, now)}更新）'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '情绪：${moodFaces[state.mood]?.label ?? state.mood} · '
                  '想做：${state.desire}（${span(now.difference(state.desireSince))}）',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        _Section(
          title: '今天',
          child: Row(
            children: [
              _Stat(label: '发生的事', value: '${todayEvents.length}'),
              _Stat(label: '念头', value: '${todayThoughts.length}'),
              _Stat(
                label: '互动',
                value:
                    '${todayEvents.where((e) => const {EventKind.chat, EventKind.face, EventKind.command, EventKind.poke}.contains(e.kind)).length}',
              ),
            ],
          ),
        ),
        const _Section(title: 'DeepSeek 消耗', child: DeepSeekUsageBar()),
        _RecentRuns(),
      ],
    );
  }
}

/// The latest 20 brain runs; tap through to the full log.
class _RecentRuns extends StatefulWidget {
  @override
  State<_RecentRuns> createState() => _RecentRunsState();
}

class _RecentRunsState extends State<_RecentRuns> {
  final _db = AppDatabase.shared;
  List<BrainRun> _runs = const [];

  @override
  void initState() {
    super.initState();
    _db.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _db.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final runs = await _db.runs(limit: 20);
    if (mounted) setState(() => _runs = runs);
  }

  void _openAll() => Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => const BrainRunsPage()),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text('浅脑执行记录', style: theme.textTheme.titleSmall),
            subtitle: const Text('每次思考和 DeepSeek 调用：为什么、想了什么、花了多少'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openAll,
          ),
          if (_runs.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Text('还没有记录'),
            ),
          for (final run in _runs)
            InkWell(
              onTap: _openAll,
              child: BrainRunTile(run: run, dense: true),
            ),
        ],
      ),
    );
  }
}

/// One row of trait changes, e.g. "黏人 +6 · 傲娇 −3".
class _TraitChanges extends StatelessWidget {
  const _TraitChanges({
    required this.title,
    required this.deltas,
    required this.empty,
    required this.show,
  });

  final String title;
  final Map<String, double> deltas;
  final String empty;
  final bool show;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final moved = [
      for (final t in Personality.traits)
        if ((deltas[t.key] ?? 0).abs() >= 0.001) (t, deltas[t.key]!),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 84,
          child: Text(title, style: theme.textTheme.bodySmall),
        ),
        Expanded(
          child: !show || moved.isEmpty
              ? Text(
                  show ? '没有变化' : empty,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                )
              : Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    for (final (trait, delta) in moved)
                      Text(
                        '${trait.label} ${formatTraitDelta(delta)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: delta > 0 ? colors.primary : colors.tertiary,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// +0.03 → "+3", −0.004 → "−0.4".
String formatTraitDelta(double delta) {
  final points = delta * 100;
  final text = points.abs() >= 1
      ? points.abs().round().toString()
      : points.abs().toStringAsFixed(1);
  return '${delta > 0 ? '+' : '−'}$text';
}

void _showPersonalityHistory(BuildContext context, MindStore store) {
  final theme = Theme.of(context);
  final preview = store.personalityPreview();
  final days = [preview, ...store.personality.history.reversed];
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Text('性格是怎么变的', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            '每天零点后按前一天的相处情况结算。常陪它玩更黏人、不傲娇；很久不来更傲娇、更独立；'
            '常让它动更活泼；常逗它更调皮；熟络了胆子变大；遇到新鲜事更好奇。',
            style: theme.textTheme.bodySmall,
          ),
          for (final (i, day) in days.indexed) ...[
            const SizedBox(height: 16),
            Text(
              i == 0 ? '${day.date}（今天，预估）' : day.date,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            for (final t in Personality.traits)
              if (day.deltas[t.key] case final delta?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${t.label} ${formatTraitDelta(delta)}：'
                    '${(day.reasons[t.key] ?? const []).join('；')}',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            if (day.deltas.isEmpty)
              Text('没有变化', style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    ),
  );
}

class _Meter extends StatelessWidget {
  const _Meter({required this.label, required this.value});

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: value, minHeight: 6),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            '${(value * 100).round()}',
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ],
    ),
  );
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        children: [
          Text(value, style: theme.textTheme.headlineSmall),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ShortTermTab extends StatelessWidget {
  const _ShortTermTab({required this.store});

  final MindStore store;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final memories = store.shortTermAt(now);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          '由本地规则从最近发生的事中提炼，不调用模型；每条都有有效期，过期自动消失。'
          '小蛛想事情和聊天时会用到它们。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        if (memories.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: Text('最近没什么值得记住的事')),
          ),
        for (final m in memories)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              leading: _Chip(m.category),
              title: Text(m.text),
              subtitle: Text(
                '${ago(m.startsAt, now)}开始 · 还剩 ${span(m.expiresAt.difference(now))}',
              ),
            ),
          ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: colors.onSecondaryContainer),
      ),
    );
  }
}

class _LongTermTab extends StatelessWidget {
  const _LongTermTab({required this.store});

  final MindStore store;

  Future<void> _analyze(BuildContext context) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('整理长期记忆？'),
        content: const Text(
          '会把最近 30 天小蛛记录的事件（包括你在对话里说的话）发送给 DeepSeek，'
          '找出跨越多天的规律。证据足够的才会生效。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('整理'),
          ),
        ],
      ),
    );
    if (go != true) return;
    final hasKey = await store.analyzeLongTerm(force: true);
    if (!context.mounted) return;
    final message = !hasKey
        ? '请先在「设置」里填写 DeepSeek API Key'
        : store.analysisError ?? '整理完成';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final active = [
      for (final m in store.longTerm)
        if (m.usableAt(now)) m,
    ];
    final candidates = [
      for (final m in store.longTerm)
        if (m.status == 'candidate' && m.userDecision != 'incorrect') m,
    ];
    final paused = [
      for (final m in store.longTerm)
        if (m.status == 'active' && m.userDecision == 'disabled') m,
    ];
    final archived = store.longTerm.where((m) => m.status == 'archived').length;
    final last = store.lastAnalysisAt;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _Section(
          title: '长期记忆',
          subtitle:
              '由 DeepSeek 分析跨天的事件得出。至少 3 个事件、覆盖 2 天、没有反例才会生效；'
              '只由聊天内容支持的结论只作为候选。每天自动整理一次。',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '生效 ${active.length} · 候选 ${candidates.length}'
                '${paused.isEmpty ? '' : ' · 暂停 ${paused.length}'}'
                '${archived == 0 ? '' : ' · 已归档 $archived'}',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                last == null ? '还没有整理过' : '上次整理：${ago(last, now)}',
                style: theme.textTheme.bodySmall,
              ),
              if (store.analysisError != null) ...[
                const SizedBox(height: 4),
                Text(
                  '上次整理失败：${store.analysisError}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: store.analyzing ? null : () => _analyze(context),
                icon: store.analyzing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome),
                label: Text(store.analyzing ? '整理中…' : '现在整理'),
              ),
            ],
          ),
        ),
        if (active.isEmpty && candidates.isEmpty && paused.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: Text('还没有长期记忆，多陪小蛛玩几天吧')),
          ),
        if (active.isNotEmpty) _GroupTitle('生效中'),
        for (final m in active) _MemoryCard(store: store, memory: m),
        if (candidates.isNotEmpty) _GroupTitle('候选（证据不足，暂不使用）'),
        for (final m in candidates) _MemoryCard(store: store, memory: m),
        if (paused.isNotEmpty) _GroupTitle('已暂停'),
        for (final m in paused) _MemoryCard(store: store, memory: m),
      ],
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard({required this.store, required this.memory});

  final MindStore store;
  final LongTermMemory memory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _showDetail(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _Chip(longTermTypes[memory.type] ?? memory.type),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      memory.title,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Text(
                    '${(memory.confidence * 100).round()}%',
                    style: theme.textTheme.labelMedium,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(memory.content, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 6),
              Text(
                [
                  '证据 ${memory.evidence.length} 条',
                  if (memory.counterEvidence.isNotEmpty)
                    '反例 ${memory.counterEvidence.length} 条',
                  if (memory.userDecision == 'confirmed') '已确认',
                  '用过 ${memory.recallCount} 次',
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showDetail(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final theme = Theme.of(context);
      void decide(String decision) {
        store.setDecision(memory.key, decision);
        Navigator.pop(context);
      }

      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          children: [
            Text(memory.title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(memory.content),
            const SizedBox(height: 12),
            Text(
              '置信度 ${(memory.confidence * 100).round()}% · 重要度 ${memory.importance}/3 · '
              '用于${memory.uses.map((u) => memoryUses[u] ?? u).join('、')}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Text('依据', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final e in memory.evidence)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('· $e', style: theme.textTheme.bodySmall),
              ),
            if (memory.counterEvidence.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('反例', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              for (final e in memory.counterEvidence)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('· $e', style: theme.textTheme.bodySmall),
                ),
            ],
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (memory.userDecision != 'confirmed')
                  FilledButton.tonal(
                    onPressed: () => decide('confirmed'),
                    child: const Text('没错'),
                  ),
                if (memory.userDecision == 'disabled')
                  OutlinedButton(
                    onPressed: () => decide(''),
                    child: const Text('恢复使用'),
                  )
                else
                  OutlinedButton(
                    onPressed: () => decide('disabled'),
                    child: const Text('暂不使用'),
                  ),
                OutlinedButton(
                  onPressed: () => decide('incorrect'),
                  child: const Text('不对，删掉'),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
