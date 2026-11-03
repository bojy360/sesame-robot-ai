import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_sesame/action_drawer.dart';
import 'package:flutter_sesame/brain/doodle.dart';
import 'package:flutter_sesame/main.dart';
import 'package:flutter_sesame/memory/mind_store.dart';
import 'package:flutter_sesame/toolbox/mini_app.dart';
import 'package:flutter_sesame/toolbox/toolbox_page.dart';
import 'package:flutter_sesame/ui/ui.dart';

void main() {
  testWidgets('shows the Sesame remote control', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.widgetWithText(AppBar, '小蛛'), findsOneWidget);
    expect(find.byTooltip('连接蓝牙'), findsOneWidget);
    // Single page: no bottom tabs.
    expect(find.byType(NavigationBar), findsOneWidget);
    for (final tab in ['首页', '记忆', '工具箱', '设置']) {
      expect(find.text(tab), findsOneWidget);
    }
    expect(find.text('挥手'), findsNothing);
    await tester.tap(find.text('动作'));
    await tester.pumpAndSettle();
    // Walking and gimbal pads side by side, stop/rest/pose in one row
    // under them, then the other motions.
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
    final stop = tester.getCenter(find.text('停止'));
    for (final label in ['休息', '模型姿态']) {
      expect(tester.getCenter(find.text(label)).dy, closeTo(stop.dy, 0.5));
    }
    expect(stop.dy, greaterThan(stand.dy));
    expect(find.text('挥手'), findsOneWidget);
    // Without Bluetooth the gimbal asks to connect first.
    await tester.tap(find.bySemanticsLabel('云台向左'));
    await tester.pump();
    expect(find.text('请先连接蓝牙'), findsOneWidget);
  });

  testWidgets('top-right entry opens the robot info page', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.byTooltip('石头剪刀布'), findsNothing);
    expect(find.byTooltip('摄像头'), findsOneWidget);
    await tester.tap(find.byTooltip('机器人信息'));
    await tester.pumpAndSettle();
    expect(find.text('机器人信息'), findsOneWidget);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('连接蓝牙后可查看'), findsOneWidget);
  });

  testWidgets('top entry opens block programming', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.tap(find.byTooltip('积木编程'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '积木编程'), findsOneWidget);
    for (final label in ['前进', '转弯', '挥手', '运行']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('camera icon opens a non-modal popover instead of a page', (
    tester,
  ) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.tap(find.byTooltip('摄像头'));
    await tester.pumpAndSettle();
    // Still on the home page, with the video bubble on top.
    expect(find.widgetWithText(AppBar, '小蛛'), findsOneWidget);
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
    await tester.tap(find.text('动作'));
    await tester.pumpAndSettle();
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('摄像头'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('摄像头'), findsNothing);
  });

  testWidgets('the middle button opens the agent chat', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    // The home tab and the home page's title.
    expect(find.text('小蛛'), findsNWidgets(2));
    await tester.tap(find.byTooltip('和小蛛说'));
    // The key is still loading (no secure storage here), so it never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('和小蛛聊天'), findsOneWidget);
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Still on the home tab.
    expect(find.widgetWithText(AppBar, '小蛛'), findsOneWidget);
  });

  testWidgets('the 工具箱 tab replaces 画板', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.tap(find.text('工具箱'));
    await tester.pump();
    expect(find.byTooltip('新建应用'), findsOneWidget);
    // The + button goes to the chat (its key never loads here, so the
    // input with the draft is not shown).
    await tester.tap(find.byTooltip('新建应用'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('和小蛛聊天'), findsOneWidget);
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

  testWidgets('bottom tabs switch to memory and settings', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.tap(find.text('记忆'));
    await tester.pumpAndSettle();
    expect(find.text('性格'), findsOneWidget);
    expect(find.text('短期记忆'), findsOneWidget);
    expect(find.text('长期记忆'), findsOneWidget);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('开启浅脑'), findsOneWidget);
    for (final item in ['让浅脑用眼睛', '手势触发动作', '每日上限', '20 次']) {
      await tester.scrollUntilVisible(find.text(item), 200);
      expect(find.text(item), findsOneWidget);
    }
    for (final item in ['API Key', '导出备份', '从备份恢复', '自动备份', '百度网盘备份']) {
      await tester.scrollUntilVisible(find.text(item), 200);
      expect(find.text(item), findsOneWidget);
    }
  });

  testWidgets('the robot\'s picture stays on home and opens in 画板', (
    tester,
  ) async {
    MindStore.shared.doodle = Doodle(
      time: DateTime.now(),
      title: '蛋糕',
      intent: '想吃东西',
      caption: '想吃蛋糕',
      strokes: [
        const DoodleStroke(say: '蛋糕', symbol: 'I', cells: [20, 21, 22]),
        const DoodleStroke(say: '蜡烛', symbol: 'Y', cells: [5]),
      ],
    );
    addTearDown(() {
      MindStore.shared
        ..doodle = null
        ..doodleHidden = false;
    });
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('想吃蛋糕'), findsOneWidget);
    // Pinned at the top right of the model area.
    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(
      tester.getCenter(find.text('想吃蛋糕')).dx,
      greaterThan(screenWidth / 2),
    );
    await tester.tap(find.text('想吃蛋糕'));
    await tester.pump();
    // A pushed page is offstage in its first frame.
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('小蛛画的蛋糕：想吃蛋糕'), findsOneWidget);
    // Replayed stroke by stroke, with each stroke's words.
    expect(find.text('蛋糕…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('蛋糕…'), findsNothing);
    // The canvas holds the picture, so it can be undone.
    final undo = find.widgetWithIcon(IconButton, Icons.undo);
    expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
  });

  testWidgets('the picture bubble can be closed until the next one', (
    tester,
  ) async {
    MindStore.shared.doodle = Doodle(
      time: DateTime.now(),
      title: '爱心',
      intent: '想你',
      caption: '想你啦',
      strokes: const [
        DoodleStroke(say: '心', symbol: 'R', cells: [40]),
      ],
    );
    addTearDown(() {
      MindStore.shared
        ..doodle = null
        ..doodleHidden = false;
    });
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('想你啦'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    expect(find.text('想你啦'), findsNothing);
    expect(MindStore.shared.doodleHidden, isTrue);
  });
}
