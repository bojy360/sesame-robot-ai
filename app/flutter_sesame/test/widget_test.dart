import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_sesame/action_drawer.dart';
import 'package:flutter_sesame/main.dart';
import 'package:flutter_sesame/settings/backup_service.dart';
import 'package:flutter_sesame/settings/robot_mode.dart';
import 'package:flutter_sesame/toolbox/mini_app.dart';
import 'package:flutter_sesame/toolbox/toolbox_page.dart';
import 'package:flutter_sesame/ui/ui.dart';

void main() {
  setUp(() => RobotModeStore.shared.value = RobotMode.motion);

  testWidgets('shows the Sesame remote control in motion mode by default', (
    tester,
  ) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.pump();
    expect(find.widgetWithText(AppBar, '小蛛机器人'), findsOneWidget);
    expect(find.byTooltip('连接蓝牙'), findsNothing);
    expect(find.text('连接小蛛'), findsOneWidget);
    expect(find.byTooltip('摄像头'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    for (final tab in ['首页', '设置']) {
      expect(find.text(tab), findsOneWidget);
    }
    expect(find.text('性格'), findsNothing);
    expect(find.text('工具箱'), findsNothing);
    expect(find.byTooltip('和小蛛说'), findsNothing);
    expect(find.byTooltip('积木编程'), findsNothing);
    expect(find.text('挥手'), findsNothing);
    expect(find.text('自由模式'), findsOneWidget);
    await tester.tap(find.text('自由模式'));
    await tester.pump();
    expect(find.text('请先连接蓝牙'), findsOneWidget);
    await tester.tap(find.text('控制'));
    await tester.pumpAndSettle();
    // Motion mode: centered walking pad only, no gimbal pad, two rows of motions.
    for (final label in ['前进', '后退', '左转', '右转', '站立']) {
      expect(find.byTooltip(label), findsOneWidget);
    }
    expect(find.byTooltip('云台回中'), findsNothing);
    for (final hidden in ['停止', '休息', '模型姿态']) {
      expect(find.text(hidden), findsNothing);
    }
    final stand = tester.getCenter(find.byTooltip('站立'));
    final wave = tester.getCenter(find.text('挥手'));
    final shake = tester.getCenter(find.text('摇摆'));
    expect(wave.dy, greaterThan(stand.dy));
    expect(shake.dy, greaterThan(wave.dy));
  });

  testWidgets('switching to gimbal mode shows camera and gimbal controls', (
    tester,
  ) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('云台模式'), 200);
    await tester.tap(find.text('云台模式'));
    await tester.pumpAndSettle();
    expect(RobotModeStore.shared.value, RobotMode.gimbal);

    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('摄像头'), findsOneWidget);
    await tester.tap(find.text('控制'));
    await tester.pumpAndSettle();
    for (final label in ['前进', '后退', '左转', '右转', '站立', '云台回中']) {
      expect(find.byTooltip(label), findsOneWidget);
    }
    for (final label in ['云台向上', '云台向下', '云台向左', '云台向右']) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    final stand = tester.getCenter(find.byTooltip('站立'));
    final gimbal = tester.getCenter(find.byTooltip('云台回中'));
    expect(gimbal.dy, closeTo(stand.dy, 0.5));
    expect(gimbal.dx, greaterThan(stand.dx));
    // Without Bluetooth the gimbal asks to connect first.
    await tester.tap(find.bySemanticsLabel('云台向左'));
    await tester.pump();
    expect(find.text('请先连接蓝牙'), findsOneWidget);
  });

  testWidgets('top-right entry opens the robot info page', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.byTooltip('石头剪刀布'), findsNothing);
    expect(find.byTooltip('摄像头'), findsNothing);
    await tester.tap(find.byTooltip('机器人信息'));
    await tester.pumpAndSettle();
    expect(find.text('机器人信息'), findsOneWidget);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('连接蓝牙后可查看'), findsOneWidget);
  });

  testWidgets('camera icon opens a non-modal popover instead of a page', (
    tester,
  ) async {
    RobotModeStore.shared.value = RobotMode.gimbal;
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.tap(find.byTooltip('摄像头'));
    await tester.pumpAndSettle();
    // Still on the home page, with the video bubble on top.
    expect(find.widgetWithText(AppBar, '小蛛机器人'), findsOneWidget);
    expect(find.text('摄像头'), findsOneWidget);
    expect(find.text('请先连接蓝牙'), findsOneWidget);
    // The bubble's arrow sits under the camera icon.
    final icon = tester.getCenter(find.byIcon(Icons.videocam_outlined));
    final bubble = tester.getRect(
      find
          .ancestor(of: find.text('摄像头'), matching: find.byType(Material))
          .first,
    );
    expect(bubble.top, greaterThanOrEqualTo(icon.dy));
    expect(icon.dx, inInclusiveRange(bubble.left, bubble.right));
    // Spans the width above the action drawer, and resizable from the grip.
    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(bubble.width, greaterThan(screenWidth - 30));
    final drawer = tester.getRect(find.byType(ActionDrawer));
    expect(bubble.bottom, lessThanOrEqualTo(drawer.top));
    await tester.drag(find.bySemanticsLabel('拖动调整大小'), const Offset(0, -80));
    await tester.pumpAndSettle();
    final resized = tester.getRect(
      find
          .ancestor(of: find.text('摄像头'), matching: find.byType(Material))
          .first,
    );
    expect(resized.height, lessThan(bubble.height - 40));
    expect(resized.width, closeTo(bubble.width, 0.5));
    // Non-modal: the page below stays usable and the bubble stays open.
    await tester.tap(find.text('控制'));
    await tester.pumpAndSettle();
    expect(find.text('挥手'), findsOneWidget);
    expect(find.text('摄像头'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('摄像头'), findsNothing);
  });

  testWidgets('the 工具箱 lists the made apps', (tester) async {
    final store = MiniAppStore.inMemory();
    var creates = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ToolboxPage(store: store, onCreate: () => creates++),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无小应用'), findsOneWidget);
    await tester.tap(find.text('让小蛛做'));
    expect(creates, 1);
    await store.create(name: '天气', icon: '🌤', html: '<p>晴</p>');
    await tester.pumpAndSettle();
    expect(find.text('天气'), findsOneWidget);
    expect(find.text('🌤'), findsOneWidget);
    // Long press deletes after asking.
    await tester.longPress(find.text('天气'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.text('暂无小应用'), findsOneWidget);
    expect(store.apps, isEmpty);
  });

  testWidgets('bottom tab switches to simplified settings', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.text('性格'), findsNothing);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('使用模式'), findsOneWidget);
    expect(find.text('动作模式'), findsOneWidget);
    expect(find.text('云台模式'), findsOneWidget);
    for (final hidden in [
      '开启浅脑',
      '本地模型',
      'DeepSeek',
      '启用 DeepSeek',
      'API Key',
      '浅脑控制动作',
      '桌面小蛛',
      '对外 Skill',
      '数据备份',
      '导出备份',
      '自动备份',
    ]) {
      expect(find.text(hidden), findsNothing);
    }
    expect(BackupService.shared.autoEnabled, isFalse);
  });
}
