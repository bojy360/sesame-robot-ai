import 'package:flutter/material.dart';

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
  const ChatEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(icon, color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 20),
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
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
    final muted = TextStyle(
      fontSize: 12,
      height: 1.45,
      color: colors.onSurfaceVariant,
    );
    final stats = message.stats;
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
        if (message.content.isNotEmpty)
          Text(
            message.content,
            style: TextStyle(
              fontSize: 15,
              height: 1.55,
              color: colors.onSurface,
            ),
          ),
        if (streaming && empty)
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        if (stats != null) ...[
          const SizedBox(height: 6),
          Text(
            [
              if (message.cancelled) '已停止',
              '首字 ${formatSeconds(stats.firstToken)}',
              if (stats.completionTokens > 0) ...[
                '${stats.tokensPerSecond.toStringAsFixed(1)} tok/s',
                '输入 ${stats.promptTokens} · 输出 ${stats.completionTokens} tokens',
              ],
              '总计 ${formatSeconds(stats.total)}',
            ].join(' · '),
            style: muted.copyWith(fontSize: 11),
          ),
        ],
      ],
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
    this.hint = '和小蛛说点什么…',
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
              style: const TextStyle(fontSize: 14, height: 1.4),
              decoration: InputDecoration(
                hintText: hint,
                isDense: true,
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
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
