import 'package:flutter/material.dart';

import '../brain/shallow_brain.dart';
import '../chat/chat_view.dart';
import 'deepseek.dart';
import 'deepseek_chat.dart';

/// Chat with 小蛛 through DeepSeek. The API key is entered here once and
/// kept in the device's secure storage.
class DeepSeekChatPage extends StatefulWidget {
  const DeepSeekChatPage({super.key, this.brain});

  /// When given, the robot's feelings and recent thoughts shape the replies.
  final ShallowBrain? brain;

  @override
  State<DeepSeekChatPage> createState() => _DeepSeekChatPageState();
}

class _DeepSeekChatPageState extends State<DeepSeekChatPage> {
  late final _chat = DeepSeekChat(brain: widget.brain);
  final _input = TextEditingController();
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
    _chat
      ..removeListener(_onChanged)
      ..dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged() {
    final error = _chat.error;
    if (error != null) {
      _chat.clearError();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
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
    final saved = await showDialog<String>(
      context: context,
      builder: (_) => const _KeyDialog(),
    );
    if (saved == null) return;
    await _chat.saveKey(saved);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(saved.isEmpty ? '已删除 API Key' : 'API Key 已保存')),
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('DeepSeek 对话'),
      actions: [
        IconButton(
          tooltip: 'API Key',
          icon: const Icon(Icons.key_outlined),
          onPressed: _chat.generating ? null : _editKey,
        ),
        IconButton(
          tooltip: '清空对话',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: _chat.messages.isEmpty || _chat.generating
              ? null
              : _chat.clearConversation,
        ),
      ],
    ),
    body: !_chat.loaded
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              _StatusPanel(chat: _chat, onEditKey: _editKey),
              Expanded(
                child: _chat.messages.isEmpty
                    ? ChatEmptyState(
                        icon: Icons.cloud_outlined,
                        title: '和小蛛聊聊',
                        body: widget.brain == null
                            ? '通过 DeepSeek 在云端回答，需要联网。'
                            : '通过 DeepSeek 在云端回答，需要联网。小蛛此刻的心情和最近的念头会带进对话，'
                                  '你说的话也会被它记在“最近发生的事”里。',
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
          ),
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
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(DeepSeekConfig.displayName, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          if (!chat.hasKey)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '先设置 DeepSeek API Key，只保存在本机安全存储中。',
                    style: muted,
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(onPressed: onEditKey, child: const Text('设置')),
              ],
            )
          else
            Row(
              children: [
                Expanded(child: Text('云端 · 按用量计费', style: muted)),
                Text('思考', style: theme.textTheme.bodySmall),
                Transform.scale(
                  scale: 0.75,
                  child: Switch(
                    value: chat.thinking,
                    onChanged: chat.generating ? null : chat.setThinking,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Enter, replace or (by saving empty) delete the API key.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('DeepSeek API Key'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          autofocus: true,
          obscureText: _obscure,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: 'sk-…',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '在 platform.deepseek.com 创建。只保存在本机安全存储中；留空保存即删除。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('保存'),
      ),
    ],
  );
}
