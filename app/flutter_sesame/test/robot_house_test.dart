import 'package:flutter_sesame/data/app_database.dart';
import 'package:flutter_sesame/house/robot_house.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> layout({String name = '桌边小屋'}) => {
  'version': 1,
  'name': name,
  'floor': '#d7b58d',
  'wall': '#a8bfb6',
  'objects': [
    {
      'type': 'plant',
      'name': '绿植',
      'x': 0.6,
      'z': 0.5,
      'scale': 1,
      'rotation': 0,
      'color': '#779967',
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'scene validates geometry, never accepts executable content or URLs',
    () {
      final json = layout();
      final object = (json['objects'] as List).single as Map;
      object['x'] = 500;
      object['color'] = 'https://remote/image.png';
      final house = RobotHouse.fromJson(json);
      expect(house.objects.single.x, 0.72);
      expect(house.objects.single.color, '#c7986b');
      object['type'] = '<script>';
      expect(() => RobotHouse.fromJson(json), throwsFormatException);
      object['type'] = 'plant';
      object['scale'] = double.infinity;
      expect(() => RobotHouse.fromJson(json), throwsFormatException);
      expect(
        () => RobotHouse.fromJson({...layout(), 'objects': []}),
        throwsFormatException,
      );
      expect(
        () => RobotHouse.fromJson({...layout(), 'version': 2}),
        throwsFormatException,
      );
    },
  );

  test(
    'house and collected stars survive reload; concurrent taps stay unique',
    () async {
      final store = HouseStore();
      await store.save(RobotHouse.fromJson(layout()));
      expect(
        await Future.wait([
          store.collect(0),
          store.collect(0),
          store.collect(1),
        ]),
        [true, false, true],
      );
      expect(await store.collect(8), isFalse);
      final reload = HouseStore();
      await reload.load();
      expect(reload.value!.name, '桌边小屋');
      expect(reload.value!.collected, {0, 1});
      final newer = RobotHouse.fromJson(layout(name: '新家'));
      await Future.wait([store.save(newer), store.collect(2)]);
      expect(store.value!.name, '新家');
      expect(store.value!.collected, {2});
      await AppDatabase.shared.setSetting(HouseStore.key, '');
    },
  );
}
