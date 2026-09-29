import 'package:flutter/material.dart';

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
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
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
      title: const Text('本地小模型'),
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
              ? const _EmptyConversation()
              : ListView.separated(
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  itemCount: _llm.messages.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 20),
                  itemBuilder: (_, index) {
                    final message =
                        _llm.messages[_llm.messages.length - 1 - index];
                    return _MessageBubble(
                      message: message,
                      streaming:
                          index == 0 && _llm.status == LlmStatus.generating,
                    );
                  },
                ),
        ),
        _Composer(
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
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final Widget body = switch (llm.status) {
      LlmStatus.idle || LlmStatus.failed => Row(
        children: [
          Expanded(
            child: Text(
              llm.status == LlmStatus.failed
                  ? '加载失败：${llm.model.error ?? '未知错误'}'
                  : downloaded == false
                  ? '首次使用需下载模型，约 ${_mb(modelSizeBytes)} MB，建议连接 Wi-Fi'
                  : '正在检查模型…',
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
                      ? '准备模型…'
                      : '下载中 ${_mb(llm.model.downloadedBytes)} / '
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
          Text('正在加载到${llm.model.useGpu ? ' GPU' : ' CPU'}…', style: muted),
        ],
      ),
      LlmStatus.ready || LlmStatus.generating => Row(
        children: [
          Expanded(
            child: Text(
              '已加载 · 用时 ${_seconds(llm.model.loadTime)}',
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
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(modelDisplayName, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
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
      Transform.scale(
        scale: 0.75,
        child: Switch(value: value, onChanged: onChanged),
      ),
    ],
  );
}

class _EmptyConversation extends StatelessWidget {
  const _EmptyConversation();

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
              child: Icon(Icons.pets, color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 20),
            Text('和小蛛聊聊', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '模型完全在手机上运行，不联网。每条回复下方会显示首字耗时和生成速度。'
              '可以切换 GPU 和思考模式对比。',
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

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.streaming});

  final LocalChatMessage message;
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
              '首字 ${_seconds(stats.firstToken)}',
              '${stats.tokensPerSecond.toStringAsFixed(1)} tok/s',
              '输入 ${stats.promptTokens} · 输出 ${stats.completionTokens} tokens',
              '总计 ${_seconds(stats.total)}',
            ].join(' · '),
            style: muted.copyWith(fontSize: 11),
          ),
        ],
      ],
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.enabled,
    required this.generating,
    required this.onSend,
    required this.onStop,
  });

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
              decoration: const InputDecoration(
                hintText: '和小蛛说点什么…',
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(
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

String _seconds(Duration? duration) => duration == null
    ? '—'
    : '${(duration.inMilliseconds / 1000).toStringAsFixed(1)}s';
