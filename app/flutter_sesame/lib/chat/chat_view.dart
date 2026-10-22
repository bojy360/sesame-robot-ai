import 'package:flutter/material.dart';

import '../ui/ui.dart';

/// One message of a chat with the robot (local model or DeepSeek).
class ChatMessage {
  ChatMessage.user(this.content) : fromUser = true;
  ChatMessage.robot() : fromUser = false, content = '';

  final bool fromUser;
  String content;

  /// Reasoning shown before the answer, when thinking is on.
  String thinking = '';

  /// Timings of a finished robot reply.
  ChatStats? stats;
  bool cancelled = false;

  /// While nothing has arrived yet: what the reply is waiting for, e.g.
  /// 「排队中… 35 秒」.
  String? waiting;

  /// The reply failed; [content] then says why.
  bool failed = false;

  /// What the reply did in the app, in order.
  final actions = <ChatAction>[];

  /// A question the reply waits on before going on, shown as a card.
  ChatConfirm? confirm;
}

/// A yes/no card in a reply, e.g. 「创建应用？」; [respond] answers it.
class ChatConfirm {
  const ChatConfirm({
    required this.title,
    required this.detail,
    required this.yes,
    required this.respond,
  });

  final String title;
  final String detail;
  final String yes;
  final ValueChanged<bool> respond;
}

/// One thing a reply did in the app, e.g. 「涂装 → 熊猫」.
class ChatAction {
  const ChatAction(this.label, {required this.ok});

  final String label;
  final bool ok;
}

/// Timings of one reply. Token counts are 0 when the backend reports none.
class ChatStats {
  const ChatStats({
    required this.promptTokens,
    required this.completionTokens,
    required this.firstToken,
    required this.total,
  });

  final int promptTokens;
  final int completionTokens;
  final Duration firstToken;
  final Duration total;

  /// Decode speed, measured after the first token.
  double get tokensPerSecond {
    final decode = total - firstToken;
    if (completionTokens <= 1 || decode.inMicroseconds <= 0) return 0;
    return (completionTokens - 1) / (decode.inMicroseconds / 1e6);
  }
}

/// Placeholder before the first message.
class ChatEmptyState extends StatelessWidget {
  const ChatEmptyState({super.key, required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => EmptyState(icon: icon, text: title);
}

/// A user bubble, or a robot reply with its reasoning (grey, above) and
/// timings (below).
class ChatMessageBubble extends StatelessWidget {
  const ChatMessageBubble({
    super.key,
    required this.message,
    required this.streaming,
  });

  final ChatMessage message;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (message.fromUser) {
      return LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.82),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                message.content,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.45,
                  color: colors.onPrimary,
                ),
              ),
            ),
          ),
        ),
      );
    }
    final muted = Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.45);
    final stats = message.stats;
    // Done actions do not count: the spinner stays until the words come.
    final empty = message.content.isEmpty && message.thinking.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (message.thinking.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: colors.outlineVariant)),
            ),
            child: Text(message.thinking, style: muted),
          ),
          const SizedBox(height: 8),
        ],
        if (message.actions.isNotEmpty) ...[
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              for (final action in message.actions) _ActionChip(action: action),
            ],
          ),
          if (message.content.isNotEmpty) const SizedBox(height: 8),
        ],
        if (message.confirm case final confirm?) ...[
          _ConfirmCard(confirm: confirm, enabled: streaming),
          if (message.content.isNotEmpty) const SizedBox(height: 8),
        ],
        if (message.content.isNotEmpty)
          Text(
            message.content,
            style: TextStyle(
              fontSize: 15,
              height: 1.55,
              color: message.failed ? colors.error : colors.onSurface,
            ),
          ),
        if (streaming &&
            message.confirm == null &&
            (empty || message.waiting != null)) ...[
          if (!empty) const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              if (message.waiting case final waiting?) ...[
                const SizedBox(width: 10),
                Text(waiting, style: muted),
              ],
            ],
          ),
        ],
        if (stats != null) ...[
          const SizedBox(height: 6),
          Text(
            [
              if (message.cancelled) '已停止',
              '首字 ${formatSeconds(stats.firstToken)}',
              if (stats.completionTokens > 0)
                '${stats.tokensPerSecond.toStringAsFixed(1)} tok/s',
              '共 ${formatSeconds(stats.total)}',
            ].join(' · '),
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({required this.action});

  final ChatAction action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = action.ok ? colors.success : colors.error;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Spacing.sm,
        vertical: Spacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            action.ok ? Icons.check_circle_rounded : Icons.error_rounded,
            size: 16,
            color: color,
          ),
          const SizedBox(width: Spacing.xs),
          Text(action.label, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _ConfirmCard extends StatelessWidget {
  const _ConfirmCard({required this.confirm, required this.enabled});

  final ChatConfirm confirm;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(confirm.title, style: theme.textTheme.titleSmall),
          if (confirm.detail.isNotEmpty) ...[
            const SizedBox(height: Spacing.xs),
            Text(
              confirm.detail,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: Spacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: enabled ? () => confirm.respond(false) : null,
                child: const Text('取消'),
              ),
              const SizedBox(width: Spacing.sm),
              FilledButton(
                onPressed: enabled ? () => confirm.respond(true) : null,
                child: Text(confirm.yes),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Text field with a send button that turns into stop while replying.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.enabled,
    required this.generating,
    required this.onSend,
    required this.onStop,
    this.hint = '说点什么…',
  });

  final String hint;
  final TextEditingController controller;
  final bool enabled;
  final bool generating;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    const buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(36, 36)),
      maximumSize: WidgetStatePropertyAll(Size(36, 36)),
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainer,
      padding: EdgeInsets.fromLTRB(
        12,
        8,
        12,
        8 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              enabled: enabled,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: const TextStyle(fontSize: 15, height: 1.4),
              decoration: InputDecoration(
                hintText: hint,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: Spacing.md,
                  vertical: 10,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          generating
              ? IconButton.filledTonal(
                  tooltip: '停止',
                  onPressed: onStop,
                  style: buttonStyle,
                  icon: const Icon(Icons.stop_rounded, size: 20),
                )
              : IconButton.filled(
                  tooltip: '发送',
                  onPressed: enabled ? onSend : null,
                  style: buttonStyle,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                ),
        ],
      ),
    );
  }
}

String formatSeconds(Duration? duration) => duration == null
    ? '—'
    : '${(duration.inMilliseconds / 1000).toStringAsFixed(1)}s';
