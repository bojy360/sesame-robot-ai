import 'package:flutter/material.dart';
import 'package:flutter_sesame/data/app_database.dart';
import 'package:flutter_sesame/home_page.dart';
import 'package:flutter_sesame/house/robot_house.dart';
import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_sesame/brain/shallow_brain.dart';
import 'package:flutter_sesame/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    await AppDatabase.shared.setSetting(HomePage.viewSettingKey, '');
    await HouseStore.room.load();
    HouseStore.room.value = RobotHouse.fixedRoom();
    await HouseStore.forest.load();
    HouseStore.forest.value = RobotHouse.fixedForest();
  });
  tearDown(() async {
    await AppDatabase.shared.setSetting(HomePage.viewSettingKey, '');
    HouseStore.room.value = RobotHouse.fixedRoom();
  });

  Future<void> launch(WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    final ble = BleRobotController();
    final brain = ShallowBrain();
    addTearDown(ble.dispose);
    addTearDown(brain.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: HomePage(ble: ble, brain: brain, showModel: false),
      ),
    );
    await tester.runAsync(() async {});
    await tester.pump();
    await tester.pump();
  }

  testWidgets('first launch shows the robot with an icon-only room switch', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previousScan = HouseStore.shared.value;
    HouseStore.shared.value = RobotHouse(
      name: '不应显示的扫描',
      floor: '#333333',
      wall: '#444444',
      objects: const [],
      createdAt: DateTime(2026),
      version: 2,
    );
    addTearDown(() => HouseStore.shared.value = previousScan);
    await launch(tester);
    expect(find.byTooltip('小蛛房间'), findsOneWidget);
    expect(find.byTooltip('只看小蛛'), findsNothing);
    expect(find.textContaining('小蛛房间 ·'), findsNothing);
    expect(find.textContaining('不应显示的扫描'), findsNothing);
    expect(find.text('建造小屋'), findsNothing);
    expect(find.text('美化场景'), findsNothing);
    expect(find.byTooltip('重建依据'), findsNothing);
    await tester.tap(find.byTooltip('小蛛房间'));
    await tester.pump();
    expect(find.byTooltip('只看小蛛'), findsOneWidget);
    expect(find.textContaining('小蛛房间 ·'), findsNothing);
    expect(
      await tester.runAsync(
        () => AppDatabase.shared.setting(HomePage.viewSettingKey),
      ),
      'room',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('both room and robot choices survive app recreation', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await launch(tester);
    await tester.tap(find.byTooltip('小蛛房间'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await launch(tester);
    expect(find.byTooltip('只看小蛛'), findsOneWidget);
    await tester.tap(find.byTooltip('只看小蛛'));
    await tester.pump();
    expect(
      await tester.runAsync(
        () => AppDatabase.shared.setting(HomePage.viewSettingKey),
      ),
      'robot',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await launch(tester);
    expect(find.byTooltip('小蛛房间'), findsOneWidget);
    expect(find.byTooltip('只看小蛛'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('room and forest switch directly and the forest is restored', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await launch(tester);
    expect(find.byTooltip('小蛛森林'), findsOneWidget);
    await tester.tap(find.byTooltip('小蛛房间'));
    await tester.pump();
    expect(find.byTooltip('小蛛房间'), findsNothing);
    await tester.tap(find.byTooltip('小蛛森林'));
    await tester.pump();
    expect(find.byTooltip('小蛛森林'), findsNothing);
    expect(find.byTooltip('小蛛房间'), findsOneWidget);
    expect(find.byTooltip('只看小蛛'), findsOneWidget);
    // Writes are chained; let the second one land before reading.
    expect(
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return AppDatabase.shared.setting(HomePage.viewSettingKey);
      }),
      'forest',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await launch(tester);
    expect(find.byTooltip('小蛛森林'), findsNothing);
    expect(find.byTooltip('只看小蛛'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
