import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_sesame/agent/agent_tool.dart';
import 'package:flutter_sesame/agent/settings_tools.dart';
import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_sesame/brain/shallow_brain.dart';
import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_sesame/cloud/deepseek_budget.dart';
import 'package:flutter_sesame/cloud/deepseek_chat.dart';
import 'package:flutter_sesame/desk/desk_pet_link.dart';
import 'package:flutter_sesame/vision/robot_eyes.dart';
import 'package:flutter_test/flutter_test.dart';

/// Replies with the next of [rounds] each time.
class _ScriptedDeepSeek extends DeepSeekService {
  _ScriptedDeepSeek(this.rounds) : super(isEnabled: () async => true);

  final List<List<DeepSeekEvent>> rounds;
  var requests = 0;

  @override
  Stream<DeepSeekEvent> stream({
    required String apiKey,
    required List<Map<String, Object>> messages,
    List<Map<String, Object>> tools = const [],
    bool thinking = false,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) => Stream.fromIterable(rounds[requests++]);
}

class _Keys extends DeepSeekKeyStore {
  @override
  Future<String?> read() async => 'sk-test';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ShallowBrain brain;
  late RobotEyes eyes;
  late DeskPetLink desk;
  late List<AgentTool> tools;
  final budget = DeepSeekBudget.shared;

  Future<AgentToolResult> update(Map<String, Object?> args) =>
      runAgentTool(tools, 'update_settings', jsonEncode(args));

  setUp(() async {
    brain = ShallowBrain();
    eyes = RobotEyes(ble: BleRobotController(), brain: brain);
    desk = DeskPetLink(brain: brain);
    tools = settingsTools(
      brain: brain,
      eyes: eyes,
      desk: desk,
      wechatSupported: true,
    );
    await budget.load();
    await budget.setEnabled(true);
    await budget.setDailyLimit(DeepSeekBudget.defaultDailyLimit);
    await budget.setMinGapMinutes(DeepSeekBudget.defaultMinGapMinutes);
  });

  test('every setting is offered, the API key is not', () {
    final update = tools.firstWhere((t) => t.name == 'update_settings');
    final keys = (update.parameters['properties']! as Map).keys;
    expect(keys, [
      'brain',
      'eyes',
      'gesture_motions',
      'auto_look',
      'desk_sync',
      'desk_wechat',
      'deepseek',
      'daily_limit',
      'min_gap_minutes',
      'auto_backup',
    ]);
    // Without eyes, desk or WeChat their switches are not offered.
    final bare = settingsTools(brain: brain).last;
    expect((bare.parameters['properties']! as Map).keys, [
      'brain',
      'deepseek',
      'daily_limit',
      'min_gap_minutes',
      'auto_backup',
    ]);
  });

  test('eyes and gestures turn on together, in order', () async {
    final result = await update({'gesture_motions': true, 'eyes': true});
    expect(result.ok, isTrue);
    expect(result.label, '眼睛 开、手势动作 开');
    expect(eyes.enabled, isTrue);
    expect(eyes.gestureMotions, isTrue);
  });

  test('a switch that needs another fails alone', () async {
    await eyes.setEnabled(false);
    final result = await update({
      'gesture_motions': true,
      'min_gap_minutes': 7,
    });
    expect(result.ok, isTrue);
    expect(result.label, '最小间隔 5 分钟');
    expect(eyes.gestureMotions, isFalse);
    expect(budget.minGapMinutes, 5);
    final data = jsonDecode(result.toModelJson()) as Map;
    expect(data['not_changed'], {'gesture_motions': '要先打开眼睛'});

    final none = await update({'auto_look': true});
    expect(none.ok, isFalse);
    expect(none.error, '要先打开眼睛');
  });

  test('desk sync and WeChat follow each other', () async {
    expect(desk.enabled, isTrue);
    expect((await update({'desk_wechat': false})).label, '同步微信 关');
    expect((await update({'desk_sync': false})).label, '同步念头 关');
    final wechat = await update({'desk_wechat': true});
    expect(wechat.ok, isFalse);
    expect(desk.syncNotices, isFalse);
  });

  test('numbers snap to the wheels', () async {
    expect((await update({'daily_limit': 47})).label, '每日上限 50 次');
    expect(budget.dailyLimit, 50);
    expect((await update({'daily_limit': 0})).label, '每日上限 无限');
    expect(budget.isUnlimited, isTrue);
    expect((await update({'daily_limit': 500})).label, '每日上限 100 次');
    expect((await update({'min_gap_minutes': 200})).label, '最小间隔 120 分钟');
  });

  test('bad values and unknown keys are refused', () async {
    for (final args in [
      {'eyes': 'yes'},
      {'daily_limit': '很多'},
      {'deepseek': true},
      {'api_key': 'sk-x'},
    ]) {
      final result = await update(args);
      expect(result.ok, isFalse, reason: '$args');
    }
    expect(budget.enabled, isTrue);
    expect(eyes.enabled, isFalse);
  });

  test('get_settings reports every section', () async {
    final result = await runAgentTool(tools, 'get_settings', '');
    expect(result.data.keys, ['brain', 'eyes', 'desk', 'deepseek', 'backup']);
    expect((result.data['deepseek']! as Map)['daily_limit'], 20);
  });

  test(
    'switching DeepSeek off ends the chat without asking it again',
    () async {
      final service = _ScriptedDeepSeek([
        [
          DeepSeekToolCalls([
            DeepSeekToolCall(
              id: 'c1',
              name: 'update_settings',
              arguments: jsonEncode({'deepseek': false}),
            ),
          ]),
        ],
      ]);
      final chat = DeepSeekChat(tools: tools, keys: _Keys(), service: service);
      await chat.load();
      await chat.send('把 DeepSeek 关了吧');
      expect(budget.enabled, isFalse);
      expect(service.requests, 1);
      final reply = chat.messages.last;
      expect(reply.failed, isFalse);
      expect(reply.actions.single.label, 'DeepSeek 关');
      expect(reply.content, '好，DeepSeek 已关闭。');
    },
  );
}
