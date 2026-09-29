import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../brain/local_chat_page.dart';
import '../brain/mind_sheet.dart';
import '../brain/shallow_brain.dart';
import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';
import '../cloud/deepseek_chat_page.dart';
import '../cloud/deepseek_usage_bar.dart';
import '../cloud/key_dialog.dart';
import '../memory/mind_store.dart';
import '../vision/robot_eyes.dart';
import 'backup_service.dart';

/// App settings: the shallow brain, the DeepSeek key and budget, memory
/// backups (manual, automatic, Baidu Netdisk) and the on-device model.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.brain, this.eyes});

  final ShallowBrain brain;

  /// The robot's camera for the brain; its switches live here.
  final RobotEyes? eyes;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _keys = DeepSeekKeyStore();
  final _budget = DeepSeekBudget.shared;
  final _backup = BackupService.shared;
  bool? _hasKey;
  bool _autoBackup = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _budget.load();
    _loadKey();
    _backup.isAutoEnabled().then((value) {
      if (mounted) setState(() => _autoBackup = value);
    });
  }

  Future<void> _loadKey() async {
    String? key;
    try {
      key = await _keys.read();
    } catch (_) {}
    if (mounted) setState(() => _hasKey = key != null);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Runs [action] with the page blocked, reporting errors.
  Future<void> _run(String failure, Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      _toast('$failure：${e.message}');
    } catch (e) {
      _toast('$failure：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editKey() async {
    final value = await showDeepSeekKeyDialog(context);
    if (value == null) return;
    await _keys.save(value);
    await _loadKey();
    _toast(value.isEmpty ? '已删除 API Key' : 'API Key 已保存');
  }

  Future<bool> _confirmRestore() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('从备份恢复？'),
          content: const Text(
            '会用备份替换小蛛现在的性格、状态、事件、念头、长期记忆和执行记录，当前数据不会保留。建议先导出一份。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('恢复'),
            ),
          ],
        ),
      ) ==
      true;

  void _restored() {
    final store = MindStore.shared;
    _toast('已恢复：${store.events.length} 件事、${store.longTerm.length} 条长期记忆');
  }

  Future<void> _export() => _run('导出失败', () async {
    final name = await _backup.exportToFile();
    if (name != null) _toast('已导出：$name');
  });

  Future<void> _import() async {
    if (!await _confirmRestore()) return;
    await _run('恢复失败', () async {
      if (await _backup.importFromFile()) _restored();
    });
  }

  Future<void> _setAutoBackup(bool value) => _run('自动备份失败', () async {
    await _backup.setAutoEnabled(value);
    if (mounted) setState(() => _autoBackup = value);
    if (value) _toast('已开启，并立即备份了一份');
  });

  Future<void> _showAutoBackups() async {
    List<BackupFile> files;
    String folder;
    try {
      files = await _backup.listAutoBackups();
      folder = await _backup.autoBackupFolder();
    } catch (e) {
      _toast('读取备份失败：$e');
      return;
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<BackupFile>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                '位置：$folder\n点一份备份即可从它恢复',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (files.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('还没有备份')),
              ),
            for (final file in files)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(file.fileName),
                subtitle: Text(
                  '${_formatTime(file.modifiedAt)} · ${(file.sizeBytes / 1024).toStringAsFixed(0)} KB',
                ),
                onTap: () => Navigator.pop(context, file),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted || !await _confirmRestore()) return;
    await _run('恢复失败', () async {
      await _backup.restoreAutoBackup(picked);
      _restored();
    });
  }

  Future<void> _shareToBaidu() => _run('百度网盘备份失败', () async {
    switch (await _backup.shareToBaidu()) {
      case BaiduShareResult.opened:
        break;
      case BaiduShareResult.unsupported:
        _toast('百度网盘备份目前只支持 Android，请先「导出备份」再手动上传');
      case BaiduShareResult.notInstalled:
        if (!mounted) return;
        final go = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('没有安装百度网盘'),
            content: const Text('安装百度网盘 App 后，就能把备份直接存到网盘里。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('去安装'),
              ),
            ],
          ),
        );
        if (go == true) await _backup.openBaiduStore();
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          fontSize: 14,
          color: theme.colorScheme.primary,
        ),
      ),
    );
    final brain = widget.brain;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      // Compact type: 14 for item titles, 12 for descriptions.
      body: ListTileTheme(
        data: ListTileThemeData(
          titleTextStyle: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 14,
            color: theme.colorScheme.onSurface,
          ),
          subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
            fontSize: 12,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        child: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              header('浅脑'),
              ListenableBuilder(
                listenable: brain,
                builder: (context, _) => SwitchListTile(
                  secondary: const Icon(Icons.psychology_outlined),
                  title: const Text('开启浅脑'),
                  subtitle: Text(switch (brain.phase) {
                    BrainPhase.off => brain.enabled ? '模型未加载' : '小蛛不会自己想事情',
                    BrainPhase.loading => '模型加载中…',
                    BrainPhase.thinking => '正在思考…',
                    _ => '想不想、什么时候想，由它的思考冲动决定',
                  }),
                  value: brain.enabled,
                  onChanged: (value) => value
                      ? enableBrain(context, brain)
                      : brain.setEnabled(false),
                ),
              ),
              if (widget.eyes case final eyes?) ...[
                header('视觉'),
                ListenableBuilder(
                  listenable: eyes,
                  builder: (context, _) => Column(
                    children: [
                      SwitchListTile(
                        secondary: const Icon(Icons.visibility_outlined),
                        title: const Text('让浅脑用眼睛'),
                        subtitle: Text(
                          eyes.enabled
                              ? '状态：${eyes.status}。约每秒用机器人摄像头拍一张，在手机上识别人、物体、手势和光线，不上传'
                              : '打开后浅脑能看见：有人来了、比了手势、桌上多了东西、灯暗了……需要蓝牙和机器人 Wi-Fi 都连着',
                        ),
                        value: eyes.enabled,
                        onChanged: eyes.setEnabled,
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.back_hand_outlined),
                        title: const Text('手势触发动作'),
                        subtitle: const Text(
                          '关闭时只换表情。打开后：👍 卖萌、✌️ 跳舞、“我爱你”鞠躬、☝️ 指向、张开手掌停下，有人来了挥手（最多每 15 秒一次）',
                        ),
                        value: eyes.gestureMotions,
                        onChanged: eyes.enabled ? eyes.setGestureMotions : null,
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.image_search_outlined),
                        title: const Text('看到新东西时仔细看'),
                        subtitle: const Text(
                          '一周内没见过的东西，自动请 DeepSeek 看图说说（最多每 30 分钟一次，计入预算）',
                        ),
                        value: eyes.autoLook,
                        onChanged: eyes.enabled ? eyes.setAutoLook : null,
                      ),
                    ],
                  ),
                ),
              ],
              header('DeepSeek 预算'),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: DeepSeekUsageBar(),
              ),
              ListenableBuilder(
                listenable: _budget,
                builder: (context, _) => Column(
                  children: [
                    _WheelTile(
                      icon: Icons.data_usage,
                      title: '每日上限',
                      subtitle: '当天调用满了，浅脑就不再自动调用',
                      value: _budget.dailyLimit,
                      unit: '次',
                      values: [for (var i = 1; i <= 100; i++) i],
                      onChanged: _budget.setDailyLimit,
                    ),
                    _WheelTile(
                      icon: Icons.timer_outlined,
                      title: '自动调用最小间隔',
                      subtitle: '两次自动调用之间至少隔这么久',
                      value: _budget.minGapMinutes,
                      unit: '分钟',
                      values: const [
                        0,
                        1,
                        2,
                        3,
                        5,
                        10,
                        15,
                        20,
                        30,
                        45,
                        60,
                        90,
                        120,
                      ],
                      onChanged: _budget.setMinGapMinutes,
                    ),
                  ],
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
                    builder: (_) => DeepSeekChatPage(brain: brain),
                  ),
                ),
              ),
              header('数据备份'),
              ListTile(
                leading: const Icon(Icons.upload_file_outlined),
                title: const Text('导出备份'),
                subtitle: const Text('性格、状态、事件、念头、长期记忆和执行记录；不含 API Key 和模型文件'),
                onTap: _export,
              ),
              ListTile(
                leading: const Icon(Icons.restore_outlined),
                title: const Text('从备份恢复'),
                subtitle: const Text('选一个导出的 JSON 文件替换当前数据'),
                onTap: _import,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.backup_outlined),
                title: const Text('自动备份'),
                subtitle: const Text(
                  '离开 App 时自动备份（最多每 6 小时一次），只保留最近 5 份。'
                  'Android 存在「文档/小蛛机器人」，卸载 App 后文件还在。',
                ),
                value: _autoBackup,
                onChanged: _setAutoBackup,
              ),
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('自动备份文件'),
                subtitle: const Text('查看，或从某一份恢复'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _showAutoBackups,
              ),
              ListTile(
                leading: const Icon(Icons.cloud_upload_outlined),
                title: const Text('百度网盘备份'),
                subtitle: const Text('生成一份备份，交给百度网盘 App 选择目录上传'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _shareToBaidu,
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
      ),
    );
  }
}

String _formatTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// A setting whose number is picked on a scroll wheel.
class _WheelTile extends StatelessWidget {
  const _WheelTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.unit,
    required this.values,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final int value;
  final String unit;
  final List<int> values;
  final ValueChanged<int> onChanged;

  Future<void> _pick(BuildContext context) async {
    var index = values.indexOf(value);
    if (index < 0) {
      index = values.indexWhere((v) => v >= value);
      if (index < 0) index = values.length - 1;
    }
    var selected = values[index];
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            SizedBox(
              height: 200,
              child: CupertinoPicker(
                scrollController: FixedExtentScrollController(
                  initialItem: index,
                ),
                itemExtent: 40,
                onSelectedItemChanged: (i) => selected = values[i],
                children: [
                  for (final v in values)
                    Center(
                      child: Text(
                        '$v $unit',
                        style: TextStyle(
                          fontSize: 20,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, selected),
                  child: const Text('确定'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: OutlinedButton.icon(
      onPressed: () => _pick(context),
      icon: const Icon(Icons.unfold_more, size: 16),
      label: Text('$value $unit', style: const TextStyle(fontSize: 12)),
    ),
    onTap: () => _pick(context),
  );
}
