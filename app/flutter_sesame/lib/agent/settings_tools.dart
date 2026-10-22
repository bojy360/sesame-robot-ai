import '../brain/brain_motion.dart';
import '../brain/shallow_brain.dart';
import '../cloud/deepseek_budget.dart';
import '../desk/desk_pet_link.dart';
import '../settings/backup_service.dart';
import '../vision/robot_eyes.dart';
import 'agent_tool.dart';

/// The 每日上限 and 最小间隔 wheels' values in the 设置 page; the agent
/// snaps to them so the page can show what it set.
const dailyLimitChoices = [10, 20, 30, 40, 50, 60, 70, 80, 90, 100];
const minGapChoices = [0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90, 120];

int _nearest(List<int> choices, int value) =>
    choices.reduce((a, b) => (b - value).abs() < (a - value).abs() ? b : a);

String _onOff(bool value) => value ? '开' : '关';

/// Tools for the 设置 page's switches and numbers. Left out on purpose:
/// the API key (never through the model), restoring a backup (overwrites
/// everything) and switching DeepSeek on (the chat itself needs it).
/// [eyes] and [desk] are optional like the page's sections;
/// [wechatSupported] says whether 同步微信 exists (Android).
List<AgentTool> settingsTools({
  required ShallowBrain brain,
  BrainMotion? motions,
  RobotEyes? eyes,
  DeskPetLink? desk,
  bool wechatSupported = false,
  DeepSeekBudget? budget,
  BackupService? backup,
}) {
  final deepSeek = budget ?? DeepSeekBudget.shared;
  final backups = backup ?? BackupService.shared;

  final switches = <String, Object>{
    'brain': {'type': 'boolean', 'description': '开启浅脑（需已下载本地模型）'},
    if (motions != null)
      'brain_motions': {
        'type': 'boolean',
        'description': '浅脑控制动作：按心情自己做动作（需浅脑开着）',
      },
    if (eyes != null) ...{
      'eyes': {'type': 'boolean', 'description': '让浅脑用眼睛（机器人摄像头）'},
      'gesture_motions': {'type': 'boolean', 'description': '手势触发动作（需眼睛开着）'},
      'auto_look': {
        'type': 'boolean',
        'description': '看到新东西时仔细看（需眼睛开着、DeepSeek 启用）',
      },
    },
    if (desk != null) ...{
      'desk_sync': {'type': 'boolean', 'description': '把念头同步到桌面小蛛'},
      if (wechatSupported)
        'desk_wechat': {
          'type': 'boolean',
          'description': '把微信提醒同步到桌面小蛛（需同步念头开着）',
        },
    },
    'deepseek': {
      'type': 'boolean',
      'enum': [false],
      'description': '只能关闭 DeepSeek；关闭后这次对话立即结束，开启要主人在设置页自己开',
    },
    'daily_limit': {
      'type': 'integer',
      'description': 'DeepSeek 每日自动调用上限，10–100（按 10 取整），0 表示无限',
    },
    'min_gap_minutes': {
      'type': 'integer',
      'description': 'DeepSeek 自动调用的最小间隔（分钟），可选 ${minGapChoices.join('、')}',
    },
    'auto_backup': {'type': 'boolean', 'description': '离开 App 时自动备份'},
  };

  Future<Map<String, Object?>> snapshot() async {
    await deepSeek.load();
    return {
      'brain': {
        'enabled': brain.enabled,
        'phase': brain.phase.name,
        if (motions != null) 'motions': motions.enabled,
      },
      if (eyes != null)
        'eyes': {
          'enabled': eyes.enabled,
          'status': eyes.enabled ? eyes.status : null,
          'gesture_motions': eyes.gestureMotions,
          'auto_look': eyes.autoLook,
        },
      if (desk != null)
        'desk': {
          'sync': desk.enabled,
          'connected_to': desk.connectedTo,
          if (wechatSupported) 'wechat': desk.syncNotices,
        },
      'deepseek': {
        'enabled': deepSeek.enabled,
        'daily_limit': deepSeek.isUnlimited ? '无限' : deepSeek.dailyLimit,
        'min_gap_minutes': deepSeek.minGapMinutes,
        'used_today': deepSeek.usedToday,
        'tokens_today': deepSeek.tokensToday,
      },
      'backup': {
        'auto': await backups.isAutoEnabled(),
        'last_auto_backup': (await backups.lastAutoBackup())?.toIso8601String(),
      },
    };
  }

  return [
    AgentTool(
      name: 'get_settings',
      description:
          '查看设置页的所有开关和数值：浅脑、浅脑控制动作、眼睛、手势、仔细看、桌面小蛛同步、'
          'DeepSeek（开关、每日上限、最小间隔、今天用量）、自动备份。',
      run: (_) async => AgentToolResult.ok('查看设置', await snapshot()),
    ),
    AgentTool(
      name: 'update_settings',
      description:
          '修改设置页的开关和数值，只给要改的项。依赖关系按顺序处理：'
          '同一次里打开眼睛和手势可以一起给。',
      parameters: {
        'type': 'object',
        'properties': switches,
        'minProperties': 1,
      },
      run: (args) async {
        await deepSeek.load();
        final done = <String>[];
        final errors = <String, String>{};
        bool? flag(String key) {
          final value = args[key];
          if (value == null || !switches.containsKey(key)) return null;
          if (value is bool) return value;
          errors[key] = '要用 true / false';
          return null;
        }

        // Prerequisites first, so they can be turned on in the same call.
        if (flag('brain') case final on?) {
          if (await brain.setEnabled(on)) {
            done.add('浅脑 ${_onOff(on)}');
          } else {
            errors['brain'] = '本地模型还没下载，要主人去「本地模型」下载';
          }
        }
        if (motions != null) {
          if (flag('brain_motions') case final on?) {
            if (on && !brain.enabled) {
              errors['brain_motions'] = '要先开启浅脑';
            } else {
              await motions.setEnabled(on);
              done.add('浅脑控制动作 ${_onOff(on)}');
            }
          }
        }
        if (eyes != null) {
          if (flag('eyes') case final on?) {
            await eyes.setEnabled(on);
            done.add('眼睛 ${_onOff(on)}');
          }
          if (flag('gesture_motions') case final on?) {
            if (on && !eyes.enabled) {
              errors['gesture_motions'] = '要先打开眼睛';
            } else {
              await eyes.setGestureMotions(on);
              done.add('手势动作 ${_onOff(on)}');
            }
          }
          if (flag('auto_look') case final on?) {
            if (on && !eyes.enabled) {
              errors['auto_look'] = '要先打开眼睛';
            } else if (on && !deepSeek.enabled) {
              errors['auto_look'] = 'DeepSeek 已关闭';
            } else {
              await eyes.setAutoLook(on);
              done.add('仔细看 ${_onOff(on)}');
            }
          }
        }
        if (desk != null) {
          if (flag('desk_sync') case final on?) {
            await desk.setEnabled(on);
            done.add('同步念头 ${_onOff(on)}');
          }
          if (flag('desk_wechat') case final on?) {
            if (on && !desk.enabled) {
              errors['desk_wechat'] = '要先打开同步念头';
            } else {
              await desk.setSyncNotices(on);
              done.add('同步微信 ${_onOff(on)}');
            }
          }
        }
        if (args['daily_limit'] case final value?) {
          if (value is! num) {
            errors['daily_limit'] = '要用整数';
          } else {
            final limit = value <= 0
                ? DeepSeekBudget.unlimited
                : _nearest(dailyLimitChoices, value.round());
            await deepSeek.setDailyLimit(limit);
            done.add(
              limit == DeepSeekBudget.unlimited ? '每日上限 无限' : '每日上限 $limit 次',
            );
          }
        }
        if (args['min_gap_minutes'] case final value?) {
          if (value is! num) {
            errors['min_gap_minutes'] = '要用整数';
          } else {
            final gap = _nearest(minGapChoices, value.round());
            await deepSeek.setMinGapMinutes(gap);
            done.add('最小间隔 $gap 分钟');
          }
        }
        if (flag('auto_backup') case final on?) {
          // Turning it on writes a backup at once.
          await backups.setAutoEnabled(on);
          done.add('自动备份 ${_onOff(on)}');
        }
        // Last, since nothing can be asked of DeepSeek after it.
        var endsChat = false;
        if (args.containsKey('deepseek')) {
          if (args['deepseek'] == false) {
            await deepSeek.setEnabled(false);
            done.add('DeepSeek 关');
            endsChat = true;
          } else {
            errors['deepseek'] = '对话里只能关闭，开启要主人去设置页';
          }
        }
        for (final key in args.keys) {
          if (!switches.containsKey(key)) errors[key] = '没有这个设置';
        }

        if (done.isEmpty) {
          return AgentToolResult.failed(
            '改设置',
            errors.isEmpty ? '没有要改的项' : errors.values.join('；'),
          );
        }
        return AgentToolResult.ok(done.join('、'), {
          'changed': done,
          if (errors.isNotEmpty) 'not_changed': errors,
          'now': await snapshot(),
        }, endsChat);
      },
    ),
  ];
}
