import 'package:flutter/material.dart';
import 'package:flutter_sesame/house/robot_house.dart';
import 'package:flutter_sesame/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'saved house appears on home with progress and a model view toggle',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await HouseStore.shared.load();
      HouseStore.shared.value = RobotHouse(
        name: '测试小屋',
        floor: '#d7b58d',
        wall: '#a8bfb6',
        objects: const [],
        createdAt: DateTime(2026),
        collected: const {0},
      );
      await tester.pumpWidget(const SesameApp(showModel: false));
      await tester.pump();
      expect(find.text('测试小屋 · ★ 1/3'), findsOneWidget);
      await tester.tap(find.byTooltip('只看小蛛'));
      await tester.pump();
      expect(find.byTooltip('回到小屋'), findsOneWidget);
      await tester.tap(find.byTooltip('回到小屋'));
      await tester.pump();
      expect(find.byTooltip('只看小蛛'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      HouseStore.shared.value = null;
    },
  );
}
