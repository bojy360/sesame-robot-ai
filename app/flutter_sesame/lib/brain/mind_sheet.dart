import 'package:flutter/material.dart';

import '../cloud/deepseek_chat_page.dart';
import '../vision/robot_eyes.dart';
import 'local_chat_page.dart';
import 'mind_state.dart';
import 'shallow_brain.dart';

/// Opens the mind panel: the thinking switch, the robot's drives and mood,
/// recent events and thoughts (with timings), and the chat test.
Future<void> showMindSheet(
  BuildContext context,
  ShallowBrain brain, {
  RobotEyes? eyes,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.7,
    maxChildSize: 0.92,
    builder: (context, scroll) => ListenableBuilder(
      listenable: Listenable.merge([brain, ?eyes]),
      builder: (context, _) =>
          _MindPanel(brain: brain, eyes: eyes, scroll: scroll),
    ),
  ),
);

/// Turns thinking on, pointing to the download when the model is missing.
Future<void> enableBrain(BuildContext context, ShallowBrain brain) async {
  if (await brain.setEnabled(true) || !context.mounted) return;
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('需要先下载本地模型'),
      content: const Text('浅脑用手机上的 Qwen3-1.7B 思考（约 1.1 GB）。下载完成后回来再点亮大脑。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('去下载'),
        ),
      ],
    ),
  );
  if (go == true && context.mounted) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const LocalChatPage()),
    );
  }
}

class _MindPanel extends StatelessWidget {
  const _MindPanel({required this.brain, this.eyes, required this.scroll});

  final ShallowBrain brain;
  final RobotEyes? eyes;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final state = brain.state;
    final now = DateTime.now();
    final status = switch (brain.phase) {
      BrainPhase.off => brain.enabled ? '模型未加载' : '已关闭，可在「设置」里开启',
      BrainPhase.loading => '模型加载中…',
      BrainPhase.idle => '清醒中',
      BrainPhase.thinking => '正在思考…',
      BrainPhase.speaking => '刚想到一件事',
    };
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      children: [
        Text('浅脑', style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(status, style: muted),
        if (brain.enabled) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Text('思考冲动', style: theme.textTheme.bodySmall),
              const SizedBox(width: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (brain.urge.value / brain.urgeThreshold).clamp(0, 1),
                    minHeight: 6,
                  ),
                ),
              ),
            ],
          ),
          if (brain.urge.sources.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('来自：${brain.urge.describe()}', style: muted),
          ],
        ],
        const SizedBox(height: 16),
        Text(
          '情绪：${moodFaces[state.mood]?.label ?? state.mood} · '
          '想做：${state.desire}（${span(now.difference(state.desireSince))}）\n'
          '性格、状态和记忆在底部「记忆」页',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: Text('念头', style: theme.textTheme.titleSmall)),
            TextButton.icon(
              onPressed: brain.enabled && !brain.isThinking ? brain.poke : null,
              icon: const Icon(Icons.bolt, size: 18),
              label: const Text('想一想'),
            ),
          ],
        ),
        if (brain.thoughts.isEmpty) Text('还没有念头', style: muted),
        for (final thought in brain.thoughts.reversed.take(20))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(thought.text, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 2),
                Text(
                  [
                    ago(thought.time, now),
                    moodFaces[thought.mood]?.label ?? thought.mood,
                    thought.desire,
                    if (thought.totalMs != null)
                      '${(thought.totalMs! / 1000).toStringAsFixed(1)}s'
                          ' · ${thought.tokensPerSecond.toStringAsFixed(1)} tok/s',
                  ].join(' · '),
                  style: muted,
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text('最近发生的事', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        if (brain.events.isEmpty) Text('没有', style: muted),
        for (final event in brain.events.reversed.take(12))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '${ago(event.time, now)} · ${event.text}',
              style: muted,
            ),
          ),
        const SizedBox(height: 16),
        if (eyes case final eyes? when eyes.enabled) ...[
          Text('眼睛', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (eyes.frame case final frame?)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    frame,
                    width: 96,
                    height: 72,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                ),
              if (eyes.frame != null) const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${eyes.sense()}\n状态：${eyes.status}'
                  '${eyes.lastLook == null ? '' : '\n刚才仔细看：${eyes.lastLook}'}',
                  style: muted,
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: eyes.frame == null || eyes.looking
                  ? null
                  : () async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        final text = await eyes.look();
                        if (text == null) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('需要先在设置里填写 DeepSeek API Key'),
                            ),
                          );
                        }
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(content: Text('没看成：$e')),
                        );
                      }
                    },
              icon: eyes.looking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('让小蛛仔细看看（DeepSeek）'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        FilledButton.tonalIcon(
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => DeepSeekChatPage(brain: brain)),
          ),
          icon: const Icon(Icons.cloud_outlined),
          label: const Text('和小蛛聊天（DeepSeek）'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const LocalChatPage()),
          ),
          icon: const Icon(Icons.chat_bubble_outline),
          label: const Text('本地模型对话测试'),
        ),
      ],
    );
  }
}
