import 'package:flutter/material.dart';

import '../ui/ui.dart';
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
                  '今日 $used / $limit 次',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              Text(
                '${_budget.tokensToday} tokens',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: Spacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.sm),
            child: LinearProgressIndicator(
              value: limit == 0 ? 1 : (used / limit).clamp(0, 1),
              minHeight: 6,
              color: full ? theme.colorScheme.error : null,
            ),
          ),
        ],
      );
    },
  );
}
