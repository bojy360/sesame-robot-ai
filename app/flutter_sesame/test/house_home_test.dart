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
    await HouseStore.lake.load();
    HouseStore.lake.value = RobotHouse.fixedLake();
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

  Set<HomeScene?> selected(WidgetTester tester) => tester
      .widget<SegmentedButton<HomeScene?>>(
        find.byType(SegmentedButton<HomeScene?>),
      )
      .selected;

  Future<String?> savedView(WidgetTester tester) =>
      tester.runAsync<String?>(() async {
        // Writes are chained; let the last one land before reading.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return AppDatabase.shared.setting(HomePage.viewSettingKey);
      });

  testWidgets('first launch shows the robot and one row of scenes', (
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
    expect(selected(tester), {null});
    expect(find.byTooltip('只看机器人'), findsOneWidget);
    for (final label in ['室内', '森林', '湖泊']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining('不应显示的扫描'), findsNothing);
    expect(find.text('建造小屋'), findsNothing);
    expect(find.byTooltip('重建依据'), findsNothing);
    await tester.tap(find.text('室内'));
    await tester.pump();
    expect(selected(tester), {HomeScene.room});
    expect(await savedView(tester), 'room');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('scenes switch directly and 机器人 returns to the robot alone', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await launch(tester);
    await tester.tap(find.text('森林'));
    await tester.pump();
    await tester.tap(find.text('湖泊'));
    await tester.pump();
    expect(selected(tester), {HomeScene.lake});
    expect(await savedView(tester), 'lake');
    await tester.pumpWidget(const SizedBox.shrink());
    await launch(tester);
    expect(selected(tester), {HomeScene.lake});
    // Tapping the shown scene keeps it; 机器人 is the way back.
    await tester.tap(find.text('湖泊'));
    await tester.pump();
    expect(selected(tester), {HomeScene.lake});
    await tester.tap(find.byTooltip('只看机器人'));
    await tester.pump();
    expect(selected(tester), {null});
    expect(await savedView(tester), 'robot');
    await tester.pumpWidget(const SizedBox.shrink());
    await launch(tester);
    expect(selected(tester), {null});
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
