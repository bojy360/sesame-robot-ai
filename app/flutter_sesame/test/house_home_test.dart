import 'package:flutter/material.dart';
import 'package:flutter_sesame/house/robot_house.dart';
import 'package:flutter_sesame/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'home displays the fixed room and hides scan generation entries',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await HouseStore.room.load();
      final previousScan = HouseStore.shared.value;
      HouseStore.shared.value = RobotHouse(
        name: '不应显示的扫描',
        floor: '#333333',
        wall: '#444444',
        objects: const [],
        createdAt: DateTime(2026),
        version: 2,
      );
      addTearDown(() {
        HouseStore.shared.value = previousScan;
        HouseStore.room.value = RobotHouse.fixedRoom();
      });
      HouseStore.room.value = RobotHouse.fixedRoom(collected: {0});
      await tester.pumpWidget(const SesameApp(showModel: false));
      await tester.pump();
      expect(find.text('小蛛房间 · ★ 1/3'), findsOneWidget);
      expect(find.textContaining('不应显示的扫描'), findsNothing);
      expect(find.text('建造小屋'), findsNothing);
      expect(find.text('美化场景'), findsNothing);
      expect(find.byTooltip('重建依据'), findsNothing);
      await tester.tap(find.byTooltip('只看小蛛'));
      await tester.pump();
      expect(find.byTooltip('回到小屋'), findsOneWidget);
      await tester.tap(find.byTooltip('回到小屋'));
      await tester.pump();
      expect(find.byTooltip('只看小蛛'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      HouseStore.room.value = RobotHouse.fixedRoom();
    },
  );
}
