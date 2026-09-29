import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';

import '../data/app_database.dart';
import 'mind_state.dart';

/// Every run of the brain, newest first: local thoughts and DeepSeek
/// calls, 20 at a time (pull up for more, pull down to refresh).
class BrainRunsPage extends StatefulWidget {
  const BrainRunsPage({super.key, this.database});

  final AppDatabase? database;

  @override
  State<BrainRunsPage> createState() => _BrainRunsPageState();
}

class _BrainRunsPageState extends State<BrainRunsPage> {
  static const _pageSize = 20;

  late final AppDatabase _db = widget.database ?? AppDatabase.shared;
  final _runs = <BrainRun>[];
  bool _loading = true;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final page = await _db.runs(limit: _pageSize);
    if (!mounted) return;
    setState(() {
      _runs
        ..clear()
        ..addAll(page);
      _hasMore = page.length == _pageSize;
      _loading = false;
    });
  }

  Future<IndicatorResult> _loadMore() async {
    if (!_hasMore || _runs.isEmpty) return IndicatorResult.noMore;
    final page = await _db.runs(limit: _pageSize, beforeId: _runs.last.id);
    if (!mounted) return IndicatorResult.success;
    setState(() {
      _runs.addAll(page);
      _hasMore = page.length == _pageSize;
    });
    return _hasMore ? IndicatorResult.success : IndicatorResult.noMore;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('浅脑执行记录')),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : EasyRefresh(
            header: const ClassicHeader(
              dragText: '下拉刷新',
              armedText: '松开刷新',
              readyText: '正在刷新…',
              processingText: '正在刷新…',
              processedText: '刷新完成',
              failedText: '刷新失败',
              showMessage: false,
            ),
            footer: const ClassicFooter(
              dragText: '上拉加载更多',
              armedText: '松开加载',
              readyText: '正在加载…',
              processingText: '正在加载…',
              processedText: '加载完成',
              noMoreText: '没有更早的记录了',
              failedText: '加载失败',
              showMessage: false,
            ),
            onRefresh: _refresh,
            onLoad: _loadMore,
            child: _runs.isEmpty
                ? ListView(
                    children: const [
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 80),
                        child: Center(child: Text('还没有执行记录')),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _runs.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) => BrainRunTile(run: _runs[i]),
                  ),
          ),
  );
}

/// One run: what kind, why it ran, what came out, and its cost.
class BrainRunTile extends StatelessWidget {
  const BrainRunTile({super.key, required this.run, this.dense = false});

  final BrainRun run;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final failed = run.status == 'failed' || run.status == 'blocked';
    final seconds = run.durationMs == null
        ? null
        : '${(run.durationMs! / 1000).toStringAsFixed(1)}s';
    final tokens = run.promptTokens + run.completionTokens;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: dense ? 8 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                run.isDeep ? Icons.cloud_outlined : Icons.psychology_outlined,
                size: 16,
                color: run.isDeep ? colors.tertiary : colors.primary,
              ),
              const SizedBox(width: 6),
              Text(
                BrainRun.kinds[run.kind] ?? run.kind,
                style: theme.textTheme.labelMedium,
              ),
              if (run.status != 'ok') ...[
                const SizedBox(width: 6),
                Text(
                  BrainRun.statuses[run.status] ?? run.status,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: failed ? colors.error : colors.onSurfaceVariant,
                  ),
                ),
              ],
              const Spacer(),
              Text(ago(run.time, DateTime.now()), style: muted),
            ],
          ),
          if (run.result.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              run.result,
              maxLines: dense ? 2 : 6,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (run.trigger.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              run.trigger,
              maxLines: dense ? 1 : 3,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          ],
          const SizedBox(height: 2),
          Text(
            [
              if (run.mood != null) moodFaces[run.mood]?.label ?? run.mood!,
              ?run.desire,
              ?run.next,
              ?seconds,
              if (tokens > 0) '$tokens tokens',
            ].join(' · '),
            style: muted,
          ),
        ],
      ),
    );
  }
}
