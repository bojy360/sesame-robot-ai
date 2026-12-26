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
import '../ui/ui.dart';
import 'robot_mode.dart';

/// App settings: the shallow brain, its motions, and the DeepSeek key/budget.
/// Desktop pet sync, external skill (MCP), and backup UI are hidden for now.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.brain, this.motions});

  final ShallowBrain brain;

  /// The brain's own motions; its switch lives here.
  final BrainMotion? motions;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _keys = DeepSeekKeyStore();
  final _budget = DeepSeekBudget.shared;
  bool? _hasKey;

  @override
  void initState() {
    super.initState();
    _budget.load();
    _loadKey();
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

  Future<void> _editKey() async {
    final value = await showDeepSeekKeyDialog(context);
    if (value == null) return;
    await _keys.save(value);
    await _loadKey();
    _toast(value.isEmpty ? '已删除 API Key' : 'API Key 已保存');
  }

  @override
  Widget build(BuildContext context) {
    final brain = widget.brain;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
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
              onChanged: (value) =>
                  value ? enableBrain(context, brain) : brain.setEnabled(false),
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
          const SectionHeader(
            '模式',
            trailing: InfoButton(
              title: '模式',
              text: '动作模式适用于无云台版本，隐藏摄像头与云台控制；云台模式显示摄像头和云台方向键。',
            ),
          ),
          ValueListenableBuilder<RobotMode>(
            valueListenable: RobotModeStore.shared,
            builder: (context, mode, _) => ListTile(
              leading: const Icon(Icons.smart_toy_outlined),
              title: const Text('使用模式'),
              trailing: SegmentedButton<RobotMode>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  for (final option in RobotMode.values)
                    ButtonSegment(value: option, label: Text(option.label)),
                ],
                selected: {mode},
                onSelectionChanged: (selection) =>
                    RobotModeStore.shared.setMode(selection.first),
              ),
            ),
          ),
        ],
      ),
    );
  }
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
