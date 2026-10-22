import 'package:flutter/material.dart';

import '../cloud/deepseek_budget.dart';
import '../cloud/deepseek_chat_page.dart';
import '../ui/ui.dart';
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
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.7,
    maxChildSize: 0.92,
    builder: (context, scroll) => ListenableBuilder(
      listenable: Listenable.merge([brain, ?eyes, DeepSeekBudget.shared]),
      builder: (context, _) =>
          _MindPanel(brain: brain, eyes: eyes, scroll: scroll),
    ),
  ),
);

/// Turns thinking on, pointing to the download when the model is missing.
Future<void> enableBrain(BuildContext context, ShallowBrain brain) async {
  if (await brain.setEnabled(true) || !context.mounted) return;
  final go = await confirmAction(
    context,
    title: '先下载本地模型？',
    message: 'Qwen3-1.7B，约 1.1 GB',
    confirm: '去下载',
  );
  if (go && context.mounted) {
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
    final muted = theme.textTheme.bodySmall;
    final state = brain.state;
    final now = DateTime.now();
    final deepSeek = DeepSeekBudget.shared.enabled;
    final status = switch (brain.phase) {
      BrainPhase.off => brain.enabled ? '模型未加载' : '已关闭',
      BrainPhase.loading => '加载中…',
      BrainPhase.idle => brain.isDrawing ? '画画中…' : '清醒',
      BrainPhase.thinking => '思考中…',
      BrainPhase.speaking => '有新念头',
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
          '想做：${state.desire}',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: Text('念头', style: theme.textTheme.titleSmall)),
            if (brain.isDrawing)
              TextButton.icon(
                onPressed: brain.stopDrawing,
                icon: const Icon(Icons.stop_rounded, size: 18),
                label: const Text('停止画画'),
              )
            else
              TextButton.icon(
                onPressed: () async {
                  final failed = await brain.draw();
                  if (failed != null && context.mounted) {
                    showToast(context, failed);
                  }
                },
                icon: const Icon(Icons.brush_rounded, size: 18),
                label: const Text('画一幅'),
              ),
            TextButton.icon(
              onPressed: brain.enabled && !brain.isThinking && !brain.isDrawing
                  ? brain.poke
                  : null,
              icon: const Icon(Icons.bolt, size: 18),
              label: const Text('想一想'),
            ),
          ],
        ),
        if (brain.thoughts.isEmpty) Text('暂无', style: muted),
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
                  ].join(' · '),
                  style: muted,
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text('最近的事', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        if (brain.events.isEmpty) Text('暂无', style: muted),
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
                  '${eyes.sense()}'
                  '${eyes.lastLook == null ? '' : '\n${eyes.lastLook}'}',
                  style: muted,
                ),
              ),
            ],
          ),
          if (deepSeek)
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
                                content: Text('请先设置 DeepSeek API Key'),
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
                label: const Text('仔细看看'),
              ),
            ),
          const SizedBox(height: 12),
        ],
        if (deepSeek) ...[
          FilledButton.tonalIcon(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => DeepSeekChatPage(brain: brain)),
            ),
            icon: const Icon(Icons.cloud_outlined),
            label: const Text('聊天'),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton.icon(
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const LocalChatPage()),
          ),
          icon: const Icon(Icons.memory_outlined),
          label: const Text('本地模型'),
        ),
      ],
    );
  }
}
