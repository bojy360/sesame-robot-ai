import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../brain/brain_motion.dart';
import '../brain/local_chat_page.dart';
import '../brain/mind_sheet.dart';
import '../brain/shallow_brain.dart';
import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';
import '../cloud/deepseek_chat_page.dart';
import '../cloud/deepseek_status_page.dart';
import '../cloud/deepseek_usage_bar.dart';
import '../cloud/key_dialog.dart';
import '../desk/desk_pet_link.dart';
import '../notice/wechat_notice.dart';
import '../vision/robot_eyes.dart';
import '../ui/ui.dart';
import '../agent/mcp_server.dart';
import 'backup_service.dart';
import 'skill_section.dart';

/// App settings: the shallow brain, the DeepSeek key and budget, memory
/// backups (manual, automatic, Baidu Netdisk) and the on-device model.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.brain,
    this.motions,
    this.eyes,
    this.desk,
    this.skill,
  });

  final ShallowBrain brain;

  /// The brain's own motions; its switch lives here.
  final BrainMotion? motions;

  /// The robot's camera for the brain; its switches live here.
  final RobotEyes? eyes;

  /// The link to the macOS desktop pet; its switch lives here.
  final DeskPetLink? desk;

  /// The MCP server for outside AIs; its switch lives here.
  final SkillServer? skill;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _keys = DeepSeekKeyStore();
  final _budget = DeepSeekBudget.shared;
  final _backup = BackupService.shared;
  bool? _hasKey;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _budget.load();
    _loadKey();
    _backup.isAutoEnabled().then((_) {
      if (mounted) setState(() {});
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
    if (mounted) showToast(context, message);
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

  Future<bool> _confirmRestore() => confirmAction(
    context,
    title: '从备份恢复？',
    message: '当前记忆会被替换',
    confirm: '恢复',
    destructive: true,
  );

  void _restored() => _toast('已恢复');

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
    if (value) _toast('已开启并备份');
  });

  Future<void> _showAutoBackups() async {
    List<BackupFile> files;
    try {
      files = await _backup.listAutoBackups();
    } catch (e) {
      _toast('读取备份失败：$e');
      return;
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<BackupFile>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Spacing.lg,
                0,
                Spacing.lg,
                Spacing.sm,
              ),
              child: Text(
                '自动备份',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (files.isEmpty)
              const EmptyState(icon: Icons.inbox_outlined, text: '还没有备份'),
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
        _toast('仅支持 Android');
      case BaiduShareResult.notInstalled:
        if (!mounted) return;
        final go = await confirmAction(
          context,
          title: '未安装百度网盘',
          confirm: '去安装',
        );
        if (go) await _backup.openBaiduStore();
    }
  });

  @override
  Widget build(BuildContext context) {
    final brain = widget.brain;
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.only(bottom: Spacing.xl),
          children: [
            const SectionHeader(
              '浅脑',
              trailing: InfoButton(
                title: '浅脑',
                text: '小蛛用手机上的本地模型自己想事情，想不想、什么时候想由它的思考冲动决定。',
              ),
            ),
            ListenableBuilder(
              listenable: brain,
              builder: (context, _) => SwitchListTile(
                secondary: const Icon(Icons.psychology_outlined),
                title: const Text('开启浅脑'),
                subtitle: switch (brain.phase) {
                  BrainPhase.off when brain.enabled => const Text('模型未加载'),
                  BrainPhase.loading => const Text('加载中…'),
                  BrainPhase.thinking => const Text('思考中…'),
                  _ => null,
                },
                value: brain.enabled,
                onChanged: (value) => value
                    ? enableBrain(context, brain)
                    : brain.setEnabled(false),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.memory_outlined),
              title: const Text('本地模型'),
              trailing: chevron,
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => const LocalChatPage()),
              ),
            ),
            if (widget.motions case final motions?) ...[
              const SectionHeader(
                '动作',
                trailing: InfoButton(
                  title: '浅脑控制动作',
                  text:
                      '浅脑想完一个念头后，按心情换表情并做个动作，比如开心挥手、兴奋跳舞、困了休息。\n\n'
                      '你或其他功能在让小蛛动时，它会等动作做完、安静 20 秒后再动；'
                      '一次只等一个动作，等超过 1 分钟就放弃。',
                ),
              ),
              ListenableBuilder(
                listenable: Listenable.merge([motions, brain]),
                builder: (context, _) => SwitchListTile(
                  secondary: const Icon(Icons.directions_run),
                  title: const Text('浅脑控制动作'),
                  subtitle: switch (motions.status) {
                    final status? when motions.enabled => Text(status),
                    _ => null,
                  },
                  value: motions.enabled && brain.enabled,
                  onChanged: brain.enabled ? motions.setEnabled : null,
                ),
              ),
            ],
            if (widget.eyes case final eyes?) ...[
              const SectionHeader(
                '视觉',
                trailing: InfoButton(
                  title: '视觉',
                  text:
                      '约每秒用机器人摄像头拍一张，在手机上识别人、物体、手势和光线，不上传。'
                      '需要蓝牙和机器人 Wi-Fi 都连着。\n\n'
                      '手势触发动作：👍 卖萌、✌️ 跳舞、“我爱你”鞠躬、☝️ 指向、张开手掌停下，'
                      '有人来了挥手，最多每 15 秒一次。\n\n'
                      '仔细看：一周内没见过的东西会请 DeepSeek 看图，最多每 30 分钟一次，计入预算。',
                ),
              ),
              ListenableBuilder(
                listenable: Listenable.merge([eyes, _budget]),
                builder: (context, _) => Column(
                  children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.visibility_outlined),
                      title: const Text('让浅脑用眼睛'),
                      subtitle: eyes.enabled ? Text(eyes.status) : null,
                      value: eyes.enabled,
                      onChanged: eyes.setEnabled,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.back_hand_outlined),
                      title: const Text('手势触发动作'),
                      value: eyes.gestureMotions,
                      onChanged: eyes.enabled ? eyes.setGestureMotions : null,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.image_search_outlined),
                      title: const Text('看到新东西时仔细看'),
                      value: eyes.autoLook && _budget.enabled,
                      onChanged: eyes.enabled && _budget.enabled
                          ? eyes.setAutoLook
                          : null,
                    ),
                  ],
                ),
              ),
            ],
            if (widget.desk case final desk?) ...[
              const SectionHeader(
                '桌面小蛛',
                trailing: InfoButton(
                  title: '桌面小蛛',
                  text:
                      '在同一 Wi-Fi 下，把浅脑的念头和情绪同步到 Mac 上的桌面小蛛。\n\n'
                      '「同步微信」把微信消息提醒也发给桌面小蛛，需先在「机器人信息」开启微信消息提醒。\n\n'
                      '局域网内不加密，同一网络里的其他设备可能收到这些内容。',
                ),
              ),
              ListenableBuilder(
                listenable: desk,
                builder: (context, _) => Column(
                  children: [
                    SwitchListTile(
                      secondary: Icon(
                        desk.connected
                            ? Icons.desktop_mac
                            : Icons.desktop_mac_outlined,
                      ),
                      title: const Text('同步念头'),
                      subtitle: desk.enabled
                          ? Text(desk.connectedTo ?? '查找中…')
                          : null,
                      value: desk.enabled,
                      onChanged: desk.setEnabled,
                    ),
                    if (WechatNoticeSource.supported)
                      SwitchListTile(
                        secondary: const Icon(Icons.chat_outlined),
                        title: const Text('同步微信'),
                        value: desk.syncNotices && desk.enabled,
                        onChanged: desk.enabled ? desk.setSyncNotices : null,
                      ),
                  ],
                ),
              ),
            ],
            const SectionHeader(
              'DeepSeek',
              trailing: InfoButton(
                title: 'DeepSeek',
                text:
                    '云端模型，按用量计费。API Key 只保存在本机安全存储中。\n\n'
                    '关闭后聊天、整理长期记忆、看图和灵感都不会调用 DeepSeek。\n\n'
                    '每日上限和最小间隔只限制浅脑的自动调用；你主动聊天和整理记忆不受限，但计入用量。',
              ),
            ),
            ListenableBuilder(
              listenable: _budget,
              builder: (context, _) => Column(
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.cloud_outlined),
                    title: const Text('启用 DeepSeek'),
                    value: _budget.enabled,
                    onChanged: _budget.setEnabled,
                  ),
                  if (_budget.enabled) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(
                        Spacing.lg,
                        0,
                        Spacing.lg,
                        Spacing.sm,
                      ),
                      child: DeepSeekUsageBar(),
                    ),
                    ListTile(
                      leading: const Icon(Icons.key_outlined),
                      title: const Text('API Key'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(switch (_hasKey) {
                            null => '',
                            true => '已设置',
                            false => '未设置',
                          }),
                          chevron,
                        ],
                      ),
                      onTap: _editKey,
                    ),
                    _WheelTile(
                      icon: Icons.data_usage,
                      title: '每日上限',
                      value: _budget.dailyLimit,
                      unit: '次',
                      values: [
                        for (var i = 10; i <= 100; i += 10) i,
                        DeepSeekBudget.unlimited,
                      ],
                      label: (v) => v == DeepSeekBudget.unlimited ? '无限' : null,
                      onChanged: _budget.setDailyLimit,
                    ),
                    _WheelTile(
                      icon: Icons.timer_outlined,
                      title: '最小间隔',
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
                    ListTile(
                      leading: const Icon(Icons.chat_bubble_outline),
                      title: const Text('和小蛛聊天'),
                      trailing: chevron,
                      onTap: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DeepSeekChatPage(brain: brain),
                        ),
                      ),
                    ),
                  ],
                  ListTile(
                    leading: const Icon(Icons.monitor_heart_outlined),
                    title: const Text('服务状态'),
                    trailing: chevron,
                    onTap: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const DeepSeekStatusPage(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.skill case final skill?) SkillSection(server: skill),
            const SectionHeader(
              '数据备份',
              trailing: InfoButton(
                title: '数据备份',
                text:
                    '备份包含性格、状态、事件、念头、长期记忆和执行记录，不含 API Key 和模型文件。\n\n'
                    '自动备份：离开 App 时备份，最多每 6 小时一次，保留最近 5 份。'
                    'Android 存在「文档/小蛛机器人」，卸载 App 后仍保留。',
              ),
            ),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('导出备份'),
              onTap: _export,
            ),
            ListTile(
              leading: const Icon(Icons.restore_outlined),
              title: const Text('从备份恢复'),
              onTap: _import,
            ),
            // Follows the service, so a change from the agent shows here.
            ListenableBuilder(
              listenable: _backup,
              builder: (context, _) => SwitchListTile(
                secondary: const Icon(Icons.backup_outlined),
                title: const Text('自动备份'),
                value: _backup.autoEnabled,
                onChanged: _setAutoBackup,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('自动备份文件'),
              trailing: chevron,
              onTap: _showAutoBackups,
            ),
            ListTile(
              leading: const Icon(Icons.cloud_upload_outlined),
              title: const Text('百度网盘备份'),
              trailing: chevron,
              onTap: _shareToBaidu,
            ),
          ],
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
    required this.value,
    required this.unit,
    required this.values,
    required this.onChanged,
    this.label,
  });

  final IconData icon;
  final String title;
  final int value;
  final String unit;
  final List<int> values;
  final ValueChanged<int> onChanged;

  /// Text for a special value (e.g. 「无限」), or null for `value unit`.
  final String? Function(int value)? label;

  String _text(int value) => label?.call(value) ?? '$value $unit';

  Future<void> _pick(BuildContext context) async {
    var index = values.indexOf(value);
    if (index < 0) {
      index = values.indexWhere((v) => v >= value);
      if (index < 0) index = values.length - 1;
    }
    var selected = values[index];
    final picked = await showModalBottomSheet<int>(
      context: context,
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
                        _text(v),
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
              padding: const EdgeInsets.fromLTRB(
                Spacing.lg,
                Spacing.sm,
                Spacing.lg,
                Spacing.lg,
              ),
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
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [Text(_text(value)), chevron],
    ),
    onTap: () => _pick(context),
  );
}
