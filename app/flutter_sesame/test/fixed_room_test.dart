import 'package:flutter_sesame/data/app_database.dart';
import 'package:flutter_sesame/house/robot_house.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() async {
    await AppDatabase.shared.setSetting(HouseStore.key, '');
    await AppDatabase.shared.setSetting(HouseStore.roomKey, '');
    await AppDatabase.shared.setSetting(HouseStore.forestKey, '');
    await AppDatabase.shared.setSetting(HouseStore.lakeKey, '');
  });

  test(
    'fixed room works without scans and has the reference furnishings',
    () async {
      final room = HouseStore(fixed: HomeScene.room);
      expect(room.value!.name, '小蛛房间');
      expect(room.value!.version, 1);
      expect(room.value!.objects.map((o) => o.type).toSet(), {
        'screen',
        'shelf',
        'plant',
        'lamp',
        'toy',
        'mug',
        'cushion',
      });
      await room.load();
      expect(room.value!.objects, hasLength(7));
      expect(scanSceneGenerationEnabled, isFalse);
    },
  );

  test(
    'room progress persists separately and never replaces the saved scan scene',
    () async {
      final generated = RobotHouse(
        name: '历史扫描',
        floor: '#555555',
        wall: '#666666',
        objects: const [
          HouseObject(
            type: 'scan',
            name: '轮廓',
            x: .4,
            z: -.2,
            scale: 1,
            rotation: 0,
            color: '#444444',
            size: [.1, .2, .1],
            sourceId: 'R1',
            cells: [
              [0, .05, 0, .05, 100, 100, 100],
            ],
          ),
        ],
        createdAt: DateTime(2026),
        version: 2,
        pointCount: 300,
      );
      final scans = HouseStore();
      await scans.save(generated);
      final before = await AppDatabase.shared.setting(HouseStore.key);
      final room = HouseStore(fixed: HomeScene.room);
      await room.load();
      expect(room.value!.name, '小蛛房间');
      expect(await room.collect(1), isTrue);
      final reopened = HouseStore(fixed: HomeScene.room);
      await reopened.load();
      expect(reopened.value!.collected, {1});
      expect(reopened.value!.objects, hasLength(7));
      expect(await AppDatabase.shared.setting(HouseStore.key), before);
      final savedScans = HouseStore();
      await savedScans.load();
      expect(savedScans.value!.name, '历史扫描');
      // Even a caller handing the fixed-room store a scan cannot change its layout.
      await room.save(generated);
      expect(room.value!.version, 1);
      expect(room.value!.name, '小蛛房间');
    },
  );

  test('forest keeps its own layout and star progress', () async {
    final forest = HouseStore(fixed: HomeScene.forest);
    expect(forest.value!.name, '小蛛森林');
    expect(forest.value!.toJson()['scene'], 'forest');
    expect(RobotHouse.fixedRoom().toJson().containsKey('scene'), isFalse);
    expect(forest.value!.objects.map((o) => o.type).toSet(), {
      'pine',
      'tree',
      'stump',
      'mushroom',
      'rock',
      'flower',
    });
    expect(await forest.collect(2), isTrue);
    final reopened = HouseStore(fixed: HomeScene.forest);
    await reopened.load();
    expect(reopened.value!.scene, HomeScene.forest);
    expect(reopened.value!.collected, {2});
    final room = HouseStore(fixed: HomeScene.room);
    await room.load();
    expect(room.value!.collected, isEmpty);
    // Scans may not use forest props.
    expect(
      () => RobotHouse.fromJson({
        ...RobotHouse.fixedForest().toJson(),
        'version': 2,
      }),
      throwsFormatException,
    );
  });

  test('lake is a third fixed scene with its own progress', () async {
    final lake = HouseStore(fixed: HomeScene.lake);
    expect(lake.value!.name, '小蛛湖泊');
    expect(lake.value!.toJson()['scene'], 'lake');
    expect(
      lake.value!.objects.map((o) => o.type),
      containsAll(['boat', 'duck', 'lily', 'reed']),
    );
    expect(
      lake.value!.objects.every(
        (o) =>
            houseObjectTypes.contains(o.type) ||
            sceneObjectTypes.contains(o.type),
      ),
      isTrue,
    );
    expect(await lake.collect(0), isTrue);
    final reopened = HouseStore(fixed: HomeScene.lake);
    await reopened.load();
    expect(reopened.value!.scene, HomeScene.lake);
    expect(reopened.value!.collected, {0});
    final forest = HouseStore(fixed: HomeScene.forest);
    await forest.load();
    expect(forest.value!.collected, isEmpty);
    expect(
      RobotHouse.fromJson(RobotHouse.fixedLake().toJson()).scene,
      HomeScene.lake,
    );
  });
}
