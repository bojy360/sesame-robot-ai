import 'package:flutter/material.dart';

import '../chat/chat_view.dart';
import '../ui/ui.dart';
import 'local_chat.dart';

/// Chat with the on-device model, to try whether it runs on this phone and
/// how fast. Each reply shows its time to first token and decode speed.
class LocalChatPage extends StatefulWidget {
  const LocalChatPage({super.key});

  @override
  State<LocalChatPage> createState() => _LocalChatPageState();
}

class _LocalChatPageState extends State<LocalChatPage> {
  final _llm = LocalChat();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool? _downloaded;

  @override
  void initState() {
    super.initState();
    _llm.addListener(_onChanged);
    _llm.model.isDownloaded().then((value) {
      if (!mounted) return;
      setState(() => _downloaded = value);
      // Loading from disk is free, so do it right away.
      if (value) _llm.load();
    });
  }

  @override
  void dispose() {
    _llm
      ..removeListener(_onChanged)
      ..dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged() {
    final error = _llm.error;
    if (error != null && _llm.status != LlmStatus.failed) {
      _llm.clearError();
      showToast(context, error);
    }
    setState(() {});
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty || _llm.status != LlmStatus.ready) return;
    _input.clear();
    _llm.send(text);
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('本地模型'),
      actions: [
        IconButton(
          tooltip: '清空对话',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed:
              _llm.messages.isEmpty || _llm.status == LlmStatus.generating
              ? null
              : _llm.clearConversation,
        ),
      ],
    ),
    body: Column(
      children: [
        _ModelPanel(llm: _llm, downloaded: _downloaded, onLoad: _llm.load),
        Expanded(
          child: _llm.messages.isEmpty
              ? const ChatEmptyState(icon: Icons.memory_outlined, title: '离线聊天')
              : ListView.separated(
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  itemCount: _llm.messages.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 20),
                  itemBuilder: (_, index) {
                    final message =
                        _llm.messages[_llm.messages.length - 1 - index];
                    return ChatMessageBubble(
                      message: message,
                      streaming:
                          index == 0 && _llm.status == LlmStatus.generating,
                    );
                  },
                ),
        ),
        ChatComposer(
          controller: _input,
          enabled: _llm.status == LlmStatus.ready,
          generating: _llm.status == LlmStatus.generating,
          onSend: _send,
          onStop: _llm.stop,
        ),
      ],
    ),
  );
}

/// Download / load state, and once loaded the backend and thinking switches.
class _ModelPanel extends StatelessWidget {
  const _ModelPanel({
    required this.llm,
    required this.downloaded,
    required this.onLoad,
  });

  final LocalChat llm;
  final bool? downloaded;
  final VoidCallback onLoad;

  static String _mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodySmall;
    final Widget body = switch (llm.status) {
      LlmStatus.idle || LlmStatus.failed => Row(
        children: [
          Expanded(
            child: Text(
              llm.status == LlmStatus.failed
                  ? '加载失败：${llm.model.error ?? '未知错误'}'
                  : downloaded == false
                  ? '未下载 · ${_mb(modelSizeBytes)} MB'
                  : '检查中…',
              style: muted,
            ),
          ),
          const SizedBox(width: 12),
          if (downloaded != null)
            FilledButton(
              onPressed: onLoad,
              child: Text(
                llm.status == LlmStatus.failed
                    ? '重试'
                    : downloaded!
                    ? '加载'
                    : '下载',
              ),
            ),
        ],
      ),
      LlmStatus.downloading => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  llm.model.downloadedBytes == 0
                      ? '准备中…'
                      : '${_mb(llm.model.downloadedBytes)} / '
                            '${_mb(modelSizeBytes)} MB',
                  style: muted,
                ),
              ),
              TextButton(
                onPressed: llm.model.cancelDownload,
                child: const Text('取消'),
              ),
            ],
          ),
          LinearProgressIndicator(value: llm.model.downloadProgress),
        ],
      ),
      LlmStatus.loading => Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text('加载中…', style: muted),
        ],
      ),
      LlmStatus.ready || LlmStatus.generating => Row(
        children: [
          Expanded(
            child: Text(
              '已加载 · ${formatSeconds(llm.model.loadTime)}',
              style: muted,
            ),
          ),
          _Toggle(
            label: 'GPU',
            value: llm.model.useGpu,
            onChanged: llm.status == LlmStatus.ready
                ? llm.model.setUseGpu
                : null,
          ),
          const SizedBox(width: 12),
          _Toggle(
            label: '思考',
            value: llm.thinking,
            onChanged: llm.status == LlmStatus.ready ? llm.setThinking : null,
          ),
        ],
      ),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        Spacing.lg,
        Spacing.sm,
        Spacing.lg,
        Spacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(modelDisplayName, style: theme.textTheme.titleSmall),
          const SizedBox(height: Spacing.xs),
          body,
        ],
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.label, required this.value, this.onChanged});

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Switch(value: value, onChanged: onChanged),
    ],
  );
}
