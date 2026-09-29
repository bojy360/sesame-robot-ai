import 'package:flutter/material.dart';

import 'deepseek_budget.dart';

/// Today's DeepSeek calls against the daily budget, as a bar that fills up.
class DeepSeekUsageBar extends StatefulWidget {
  const DeepSeekUsageBar({super.key, this.budget});

  final DeepSeekBudget? budget;

  @override
  State<DeepSeekUsageBar> createState() => _DeepSeekUsageBarState();
}

class _DeepSeekUsageBarState extends State<DeepSeekUsageBar> {
  late final DeepSeekBudget _budget = widget.budget ?? DeepSeekBudget.shared;

  @override
  void initState() {
    super.initState();
    _budget.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _budget,
    builder: (context, _) {
      final theme = Theme.of(context);
      final used = _budget.usedToday;
      final limit = _budget.dailyLimit;
      final full = used >= limit;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '今天 DeepSeek 已用 $used / $limit 次',
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                ),
              ),
              Text(
                '${_budget.tokensToday} tokens',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: limit == 0 ? 1 : (used / limit).clamp(0, 1),
              minHeight: 8,
              color: full ? theme.colorScheme.error : null,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            full
                ? '预算已用完：浅脑今天不会再自动调用 DeepSeek（你主动聊天和整理不受限）'
                : '浅脑自动调用每次间隔至少 ${_budget.minGapMinutes} 分钟；你主动聊天和整理不受限，但也计入用量',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    },
  );
}
