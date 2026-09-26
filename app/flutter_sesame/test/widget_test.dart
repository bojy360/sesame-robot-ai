import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_sesame/main.dart';

void main() {
  testWidgets('shows the Sesame remote control', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.text('Sesame 机器人'), findsOneWidget);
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
}
