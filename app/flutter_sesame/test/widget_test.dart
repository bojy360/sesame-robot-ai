import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_sesame/main.dart';

void main() {
  testWidgets('shows the Sesame remote control', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.text('机器人'), findsOneWidget);
    expect(find.byTooltip('连接蓝牙'), findsOneWidget);
    // Single page: no bottom tabs.
    expect(find.byType(NavigationBar), findsOneWidget);
    for (final tab in ['首页', '记忆', '设置']) {
      expect(find.text(tab), findsOneWidget);
    }
    expect(find.text('挥手'), findsNothing);
    await tester.tap(find.text('动作'));
    await tester.pumpAndSettle();
    // Direction pad, stop and rest, then the other motions.
    for (final label in ['前进', '后退', '左转', '右转', '站立']) {
      expect(find.byTooltip(label), findsOneWidget);
    }
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('休息'), findsOneWidget);
    expect(find.text('挥手'), findsOneWidget);
  });

  testWidgets('top-right entry opens the robot info page', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.byTooltip('石头剪刀布'), findsNothing);
    expect(find.byTooltip('摄像头'), findsOneWidget);
    await tester.tap(find.byTooltip('机器人信息'));
    await tester.pumpAndSettle();
    expect(find.text('机器人信息'), findsOneWidget);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('连接蓝牙后才能读取机器人的网络状态'), findsOneWidget);
  });

  testWidgets('camera icon opens a non-modal popover instead of a page', (
    tester,
  ) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    await tester.tap(find.byTooltip('摄像头'));
    await tester.pumpAndSettle();
    // Still on the home page, with the video bubble on top.
    expect(find.text('机器人'), findsOneWidget);
    expect(find.text('摄像头'), findsOneWidget);
    expect(find.text('请先连接蓝牙，App 需要通过蓝牙读取机器人的 IP 地址'), findsOneWidget);
    // The bubble's arrow sits under the camera icon.
    final icon = tester.getCenter(find.byIcon(Icons.videocam_outlined));
    final bubble = tester.getRect(
      find
          .ancestor(of: find.text('摄像头'), matching: find.byType(Material))
          .first,
    );
    expect(bubble.top, greaterThanOrEqualTo(icon.dy));
    expect(icon.dx, inInclusiveRange(bubble.left, bubble.right));
    // Smaller than the screen by default, and resizable from the grip.
    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(bubble.width, lessThan(screenWidth * 0.6 + 1));
    await tester.drag(find.bySemanticsLabel('拖动调整大小'), const Offset(-100, 80));
    await tester.pumpAndSettle();
    final resized = tester.getRect(
      find
          .ancestor(of: find.text('摄像头'), matching: find.byType(Material))
          .first,
    );
    expect(resized.width, greaterThan(bubble.width + 40));
    expect(resized.height, greaterThan(bubble.height + 40));
    expect(resized.right, closeTo(bubble.right, 0.5));
    // Non-modal: the page below stays usable and the bubble stays open.
    await tester.tap(find.text('动作'));
    await tester.pumpAndSettle();
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('摄像头'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('摄像头'), findsNothing);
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
}
