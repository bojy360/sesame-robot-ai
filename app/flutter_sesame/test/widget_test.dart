import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_sesame/main.dart';

void main() {
  testWidgets('shows the Sesame remote control', (tester) async {
    await tester.pumpWidget(const SesameApp(showModel: false));
    expect(find.text('Sesame 机器人'), findsOneWidget);
    expect(find.text('首页'), findsOneWidget);
    expect(find.byTooltip('连接蓝牙'), findsOneWidget);
    expect(find.text('挥手'), findsNothing);
    await tester.tap(find.text('动作'));
    await tester.pumpAndSettle();
    expect(find.text('挥手'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    await tester.tap(find.text('控制'));
    await tester.pumpAndSettle();
    expect(find.text('机器人地址'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('紧急停止'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('紧急停止'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(ActionChip, '休息'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.widgetWithText(ActionChip, '休息'), findsOneWidget);
  });
}
