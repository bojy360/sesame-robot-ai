import 'package:flutter/material.dart';

import '../brain/shallow_brain.dart';
import '../chat/chat_view.dart';
import '../ui/ui.dart';
import 'deepseek.dart';
import 'deepseek_budget.dart';
import 'deepseek_chat.dart';
import 'key_dialog.dart';

/// Chat with 小蛛 through DeepSeek. The API key is entered here once and
/// kept in the device's secure storage.
class DeepSeekChatPage extends StatefulWidget {
  const DeepSeekChatPage({super.key, this.brain, this.chat, this.draft});

  /// When given, the robot's feelings and recent thoughts shape the replies.
  final ShallowBrain? brain;

  /// A chat owned by the caller (kept when the page closes); otherwise the
  /// page makes its own.
  final DeepSeekChat? chat;

  /// Text to start the input with, e.g. 「帮我做一个小应用：」.
  final String? draft;

  @override
  State<DeepSeekChatPage> createState() => _DeepSeekChatPageState();
}

class _DeepSeekChatPageState extends State<DeepSeekChatPage> {
  late final _chat = widget.chat ?? DeepSeekChat(brain: widget.brain);
  late final _input = TextEditingController(text: widget.draft);
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _chat
      ..addListener(_onChanged)
      ..load();
  }

  @override
  void dispose() {
    _chat.removeListener(_onChanged);
    if (widget.chat == null) _chat.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged() {
    final error = _chat.error;
    if (error != null) {
      _chat.clearError();
      showToast(context, error);
    }
    setState(() {});
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty || !_chat.hasKey || _chat.generating) return;
    _input.clear();
    _chat.send(text);
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _editKey() async {
    final saved = await showDeepSeekKeyDialog(context);
    if (saved == null) return;
    await _chat.saveKey(saved);
    if (!mounted) return;
    showToast(context, saved.isEmpty ? '已删除 API Key' : 'API Key 已保存');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('和小蛛聊天'),
      actions: [
        IconButton(
          tooltip: '清空对话',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: _chat.messages.isEmpty || _chat.generating
              ? null
              : _chat.clearConversation,
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: DeepSeekBudget.shared,
      builder: (context, _) => _body(),
    ),
  );

  Widget _body() => !DeepSeekBudget.shared.enabled
      ? const EmptyState(icon: Icons.cloud_off_outlined, text: 'DeepSeek 已关闭')
      : !_chat.loaded
      ? const Center(child: CircularProgressIndicator())
      : Column(
          children: [
            _StatusPanel(chat: _chat, onEditKey: _editKey),
            Expanded(
              child: _chat.messages.isEmpty
                  ? const ChatEmptyState(
                      icon: Icons.cloud_outlined,
                      title: '和小蛛聊聊',
                    )
                  : ListView.separated(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                      itemCount: _chat.messages.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 20),
                      itemBuilder: (_, index) => ChatMessageBubble(
                        message:
                            _chat.messages[_chat.messages.length - 1 - index],
                        streaming: index == 0 && _chat.generating,
                      ),
                    ),
            ),
            ChatComposer(
              controller: _input,
              enabled: _chat.hasKey && !_chat.generating,
              generating: _chat.generating,
              onSend: _send,
              onStop: _chat.stop,
            ),
          ],
        );
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({required this.chat, required this.onEditKey});

  final DeepSeekChat chat;
  final VoidCallback onEditKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        Spacing.lg,
        Spacing.xs,
        Spacing.sm,
        Spacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            Expanded(
              child: Text(
                DeepSeekConfig.displayName,
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (!chat.hasKey)
              TextButton(onPressed: onEditKey, child: const Text('设置 API Key'))
            else ...[
              Text('思考', style: theme.textTheme.bodySmall),
              Switch(
                value: chat.thinking,
                onChanged: chat.generating ? null : chat.setThinking,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
