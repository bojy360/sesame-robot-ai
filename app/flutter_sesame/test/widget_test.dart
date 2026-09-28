import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_sesame/main.dart';

void main() {
  testWidgets('shows the Sesame remote control', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.text('机器人'), findsOneWidget);
    expect(find.byTooltip('连接蓝牙'), findsOneWidget);
    // Single page: no bottom tabs.
    expect(find.byType(NavigationBar), findsNothing);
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
}
