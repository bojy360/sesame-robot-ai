import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../brain/local_chat_page.dart';
import '../brain/mind_sheet.dart';
import '../brain/shallow_brain.dart';
import '../cloud/deepseek.dart';
import '../cloud/deepseek_chat_page.dart';
import '../cloud/key_dialog.dart';
import '../memory/mind_store.dart';

/// App settings: the DeepSeek API key, backup and restore of the robot's
/// memory, and the on-device model.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.brain, this.store});

  final ShallowBrain brain;
  final MindStore? store;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _keys = DeepSeekKeyStore();
  late final MindStore _store = widget.store ?? MindStore.shared;
  bool? _hasKey;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadKey();
  }

  Future<void> _loadKey() async {
    String? key;
    try {
      key = await _keys.read();
    } catch (_) {}
    if (mounted) setState(() => _hasKey = key != null);
  }

  void _toast(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _editKey() async {
    final value = await showDeepSeekKeyDialog(context);
    if (value == null) return;
    await _keys.save(value);
    await _loadKey();
    _toast(value.isEmpty ? '已删除 API Key' : 'API Key 已保存');
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      await _store.init();
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final name =
          '小蛛记忆备份_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}.json';
      final bytes = utf8.encode(
        const JsonEncoder.withIndent(' ').convert(_store.toJson()),
      );
      final uri = await FilePicker.saveFile(
        dialogTitle: '导出小蛛的记忆',
        fileName: name,
        bytes: bytes,
        mimeType: 'application/json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (uri != null) _toast('已导出：$name');
    } catch (e) {
      _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从备份恢复？'),
        content: const Text('会用备份文件替换小蛛现在的性格、状态、事件、念头和长期记忆，当前数据不会保留。建议先导出一份。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('选择文件'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择小蛛的记忆备份',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (files.isEmpty) return;
      final json = jsonDecode(utf8.decode(await files.first.readAsBytes()));
      if (json is! Map<String, dynamic>) {
        throw const FormatException('文件内容不正确');
      }
      await _store.init();
      await _store.importBackup(json);
      _toast('已恢复：${_store.events.length} 件事、${_store.longTerm.length} 条长期记忆');
    } on FormatException catch (e) {
      _toast('恢复失败：${e.message}');
    } catch (e) {
      _toast('恢复失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          children: [
            header('浅脑'),
            ListenableBuilder(
              listenable: widget.brain,
              builder: (context, _) => SwitchListTile(
                secondary: const Icon(Icons.psychology_outlined),
                title: const Text('开启浅脑'),
                subtitle: Text(switch (widget.brain.phase) {
                  BrainPhase.off =>
                    widget.brain.enabled ? '模型未加载' : '小蛛不会自己想事情',
                  BrainPhase.loading => '模型加载中…',
                  BrainPhase.thinking => '正在思考…',
                  _ => '醒着时大约每 1～1.5 分钟想一次，用本地模型',
                }),
                value: widget.brain.enabled,
                onChanged: (value) => value
                    ? enableBrain(context, widget.brain)
                    : widget.brain.setEnabled(false),
              ),
            ),
            header('DeepSeek'),
            ListTile(
              leading: const Icon(Icons.key_outlined),
              title: const Text('API Key'),
              subtitle: Text(
                _hasKey == null
                    ? '读取中…'
                    : _hasKey!
                    ? '已设置 · 只保存在本机安全存储中'
                    : '未设置 · DeepSeek 对话和长期记忆整理需要它',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _editKey,
            ),
            ListTile(
              leading: const Icon(Icons.cloud_outlined),
              title: const Text('和小蛛聊天'),
              subtitle: const Text('${DeepSeekConfig.displayName} · 按用量计费'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => DeepSeekChatPage(brain: widget.brain),
                ),
              ),
            ),
            header('数据备份'),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('导出备份'),
              subtitle: const Text(
                '性格、状态、事件、念头和长期记忆，保存为 JSON 文件；不含 API Key 和模型文件',
              ),
              onTap: _export,
            ),
            ListTile(
              leading: const Icon(Icons.restore_outlined),
              title: const Text('从备份恢复'),
              subtitle: const Text('用导出的 JSON 文件替换当前记忆'),
              onTap: _import,
            ),
            header('本地模型'),
            ListTile(
              leading: const Icon(Icons.memory_outlined),
              title: const Text('本地模型与对话测试'),
              subtitle: const Text('浅脑使用的 Qwen3-1.7B：下载、加载、测速'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => const LocalChatPage()),
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}
