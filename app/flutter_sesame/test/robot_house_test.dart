import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_sesame/data/app_database.dart';
import 'package:flutter_sesame/house/house_builder.dart';
import 'package:flutter_sesame/house/house_scan.dart';
import 'package:flutter_sesame/house/robot_house.dart';
import 'package:flutter_sesame/vision/world_view.dart';
import 'package:flutter_sesame/vision/scan_history.dart';
import 'package:flutter_sesame/vision/vision_engine.dart';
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

Uint8List points(int count) {
  final bytes = ByteData(count * 16);
  for (var i = 0; i < count; i++) {
    bytes.setFloat32(i * 16, (i % 100) / 100, Endian.little);
    bytes.setFloat32(i * 16 + 4, 0.5, Endian.little);
    bytes.setFloat32(i * 16 + 8, 0.2, Endian.little);
    bytes.setUint8(i * 16 + 12, 120);
  }
  return bytes.buffer.asUint8List();
}

List<ScanView> scanViews() => [
  const ScanView('点云斜视', '/9j/2Q=='),
  const ScanView('点云俯视', '/9j/2Q=='),
  const ScanView('点云侧视', '/9j/2Q=='),
];

class FakeDeepSeek extends DeepSeekService {
  FakeDeepSeek(this.output);
  final String output;
  List<Map<String, Object>>? sent;
  bool? jsonRequested;
  @override
  Future<({String content, int promptTokens, int completionTokens})> complete({
    required String apiKey,
    required List<Map<String, Object>> messages,
    bool json = false,
    double temperature = 0,
  }) async {
    sent = messages;
    jsonRequested = json;
    return (content: output, promptTokens: 100, completionTokens: 60);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('scan is bounded and excludes invalid or far points', () {
    final scan = HouseScan.fromPoints(points(100000));
    expect(scan.usable, isTrue);
    expect(scan.samples.length, lessThanOrEqualTo(512));
    final bad = points(300);
    final data = ByteData.sublistView(bad);
    for (var i = 0; i < 300; i++) {
      data.setFloat32(i * 16, double.nan, Endian.little);
    }
    expect(HouseScan.fromPoints(bad).usable, isFalse);
    expect(HouseScan.fromPoints(points(100)).usable, isFalse);
  });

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

  test(
    'builder sends final point-cloud views and anchors all output to scan regions',
    () async {
      final scan = HouseScan.fromPoints(points(300));
      final region = scan.regions.single;
      final service = FakeDeepSeek(
        jsonEncode({
          'name': '扫描世界',
          'objects': [
            {
              'sourceId': region.id,
              'type': 'screen',
              'name': '屏幕',
              'confidence': 0.95,
              'evidence': '点云斜视和侧视中的薄竖面',
              'x': 999,
              'z': -999,
              'size': [9, 9, 9],
              'color': '#ffffff',
            },
          ],
        }),
      );
      RobotHouse? saved;
      final house =
          await HouseBuilder(
            service: service,
            readKey: () async => 'test',
            save: (value) async {
              saved = value;
            },
          ).build(
            scan,
            views: scanViews(),
            photos: [
              HousePhoto(Uint8List.fromList([1, 2, 3]), pan: 90, tilt: 70),
            ],
          );
      expect(service.jsonRequested, isTrue);
      final sent = jsonEncode(service.sent);
      expect(sent, contains('samples_xyz_rgb'));
      expect(sent, contains('主证据'));
      expect(sent, contains('点云俯视'));
      expect(sent, contains('high'));
      expect(sent, contains('data:image/jpeg;base64,AQID'));
      expect(saved, same(house));
      expect(house.version, 2);
      expect(house.views.length, 3);
      expect(house.pointCount, scan.pointCount);
      expect(house.objects.single.sourceId, region.id);
      expect(house.objects.single.x, (region.bounds[0] + region.bounds[3]) / 2);
      expect(house.objects.single.color, region.color);
      expect(
        house.objects.single.size![0],
        closeTo(region.bounds[3] - region.bounds[0], 1e-9),
      );
      expect(house.collected, isEmpty);
      var replaced = false;
      await expectLater(
        HouseBuilder(
          service: FakeDeepSeek(
            jsonEncode({
              'objects': [
                {
                  'sourceId': 'R999',
                  'type': 'plant',
                  'confidence': 1,
                  'evidence': 'invented',
                },
              ],
            }),
          ),
          readKey: () async => 'test',
          save: (_) async {
            replaced = true;
          },
        ).build(scan, views: scanViews()),
        throwsFormatException,
      );
      expect(replaced, isFalse);
    },
  );

  test(
    'no furniture count is forced and unrecognized geometry is retained',
    () {
      final scan = HouseScan.fromPoints(points(300));
      final house = scan.reconstruct({
        'name': '扫描轮廓',
        'objects': [],
      }, scanViews());
      expect(house.objects.length, scan.regions.length);
      expect(house.objects.single.type, 'scan');
      expect(house.objects.single.cells, isNotEmpty);
      expect(house.objects.single.evidence, contains('保留扫描轮廓'));
      final restored = RobotHouse.fromJson(
        jsonDecode(jsonEncode(house.toJson())),
      );
      expect(restored.version, 2);
      expect(restored.objects.single.cells, house.objects.single.cells);
      expect(restored.views, house.views);
    },
  );

  test(
    'low confidence never replaces observed silhouettes with guessed furniture',
    () {
      final scan = HouseScan.fromPoints(points(300));
      final house = scan.reconstruct({
        'objects': [
          {
            'sourceId': scan.regions.single.id,
            'type': 'plant',
            'name': '盆栽',
            'confidence': 0.4,
            'evidence': '不确定的局部轮廓',
          },
        ],
      }, scanViews());
      expect(house.objects.single.type, 'scan');
    },
  );

  test('table pixels do not connect separate observed objects', () {
    final cloud = <List<double>>[];
    for (var x = 0; x < 100; x++) {
      for (var y = 0; y < 100; y++) {
        cloud.add([x / 100, y / 100, 0]);
      }
    }
    for (final offset in [0.1, 0.7]) {
      for (var x = 0; x < 7; x++) {
        for (var y = 0; y < 7; y++) {
          for (var z = 0; z < 7; z++) {
            cloud.add([offset + x * 0.015, 0.4 + y * 0.015, 0.07 + z * 0.015]);
          }
        }
      }
    }
    final bytes = ByteData(cloud.length * 16);
    for (var i = 0; i < cloud.length; i++) {
      for (var axis = 0; axis < 3; axis++) {
        bytes.setFloat32(i * 16 + axis * 4, cloud[i][axis], Endian.little);
      }
      bytes.setUint8(i * 16 + 12, 200);
    }
    final scan = HouseScan.fromPoints(bytes.buffer.asUint8List());
    expect(scan.regions.length, 2);
    expect(scan.regions.every((r) => r.bounds[2] > 0), isTrue);
    expect(scan.samples.length, lessThanOrEqualTo(512));
  });

  test(
    'missing final cloud images blocks generation instead of making a generic room',
    () async {
      final service = FakeDeepSeek(jsonEncode(layout()));
      await expectLater(
        HouseBuilder(
          service: service,
          readKey: () async => 'test',
        ).build(HouseScan.fromPoints(points(300))),
        throwsStateError,
      );
      expect(service.sent, isNull);
    },
  );

  test(
    'snapshot is isolated from later frames and freezing keeps the final cloud stable',
    () async {
      VisionResult frame(int count) => VisionResult.fromMap({
        'width': 640,
        'height': 480,
        'intrinsics': [500.0, 500.0, 320.0, 240.0],
        'pose': null,
        'markers': [],
        'boxes': [],
        'objects': [],
        'points': points(count),
        'replacePoints': true,
        'stats': {
          'trackMs': 1,
          'depthMs': 1,
          'depthStatus': 'ok',
          'points': count,
          'mapped': 0,
        },
      });
      final world = VisionWorldController();
      world.update(frame(300), markerSize: 0.05);
      world.freeze();
      world.update(frame(600), markerSize: 0.05);
      final scan = await world.snapshot();
      expect(scan.pointCount, 300);
      expect(scan.regions, isNotEmpty);
      world.resume();
      world.update(frame(600), markerSize: 0.05);
      expect((await world.snapshot()).pointCount, 600);
      expect(scan.pointCount, 300);
    },
  );

  test('no scan or key never calls the model or replaces the home', () async {
    final service = FakeDeepSeek(jsonEncode(layout()));
    final builder = HouseBuilder(service: service, readKey: () async => null);
    await expectLater(
      builder.build(HouseScan.fromPoints(points(100))),
      throwsStateError,
    );
    await expectLater(
      builder.build(HouseScan.fromPoints(points(300)), views: scanViews()),
      throwsStateError,
    );
    expect(service.sent, isNull);
  });
  test(
    'saved history rebuilds repeatedly from its own points and labels',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'sesame-house-history-',
      );
      try {
        final store = ScanHistoryStore(directory: directory);
        final record = await store.save(
          PointCloudSnapshot(points(300), {
            'type': 'state',
            'objects': [
              {
                'label': '显示器',
                'position': [0.5, 0.5, 0.2],
                'size': [0.2, 0.1, 0.3],
              },
            ],
          }),
          complete: false,
        );
        final world = VisionWorldController();
        // A different active world must not leak into the chosen history.
        world.restore(PointCloudSnapshot(points(900), {}));
        world.restore(await store.read(record));
        final scan = await world.snapshot();
        expect(scan.pointCount, 300);
        expect(scan.objects.single['label'], '显示器');
        final service = FakeDeepSeek(
          jsonEncode({'name': '历史小屋', 'objects': []}),
        );
        final saved = <RobotHouse>[];
        final builder = HouseBuilder(
          service: service,
          readKey: () async => 'test',
          save: (house) async {
            saved.add(house);
          },
        );
        for (var attempt = 0; attempt < 2; attempt++) {
          final house = await builder.build(scan, views: scanViews());
          expect(house.pointCount, 300);
          expect(house.objects.single.sourceId, scan.regions.single.id);
          expect(house.objects.single.color, scan.regions.single.color);
          expect(
            house.objects.single.x,
            (scan.regions.single.bounds[0] + scan.regions.single.bounds[3]) / 2,
          );
        }
        expect(saved, hasLength(2));
        expect(jsonEncode(service.sent), contains('显示器'));
        expect(jsonEncode(service.sent), isNot(contains('辅助参考画面相机')));
        expect((await store.list()).single.id, record.id);
        expect((await store.read(record)).points, points(300));
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );
}
