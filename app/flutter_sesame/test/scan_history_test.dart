import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_sesame/vision/scan_history.dart';
import 'package:flutter_sesame/vision/world_view.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List cloud() {
  final data = ByteData(48);
  for (var i = 0; i < 3; i++) {
    data.setFloat32(i * 16, i - 0.125, Endian.little);
    data.setFloat32(i * 16 + 4, 0.345, Endian.little);
    data.setFloat32(i * 16 + 8, 0.678, Endian.little);
    data.setUint32(i * 16 + 12, 0x123456ff, Endian.big);
  }
  return data.buffer.asUint8List();
}

void main() {
  late Directory directory;
  late ScanHistoryStore store;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sesame-scans-');
    store = ScanHistoryStore(directory: directory);
  });
  tearDown(() async => directory.delete(recursive: true));

  test(
    'lossless persistence survives a fresh store and preserves display state',
    () async {
      final points = cloud();
      final state = <String, dynamic>{
        'type': 'state',
        'markerSize': 0.05,
        'pose': null,
        'map': [
          {'id': 3, 'pose': List.filled(16, 0)},
        ],
        'objects': [],
      };
      final record = await store.save(
        PointCloudSnapshot(points, state),
        complete: true,
      );
      final reopened = ScanHistoryStore(directory: directory);
      final list = await reopened.list();
      expect(list.single.id, record.id);
      expect(list.single.complete, isTrue);
      final restored = await reopened.read(list.single);
      expect(restored.points, orderedEquals(points));
      expect(restored.state, state);
      expect(restored.pointCount, 3);
    },
  );

  test(
    'independent scans are newest first; deleting one leaves the other intact',
    () async {
      final snapshot = PointCloudSnapshot(cloud(), {});
      final first = await store.save(snapshot, complete: true);
      final second = await store.save(snapshot, complete: false);
      final records = await store.list();
      expect(records.map((e) => e.id), [second.id, first.id]);
      expect(records.first.complete, isFalse);
      await store.delete(first);
      expect((await store.list()).single.id, second.id);
      expect((await store.read(second)).points, cloud());
    },
  );

  test('empty and malformed clouds cannot become history entries', () async {
    for (final bytes in [Uint8List(0), Uint8List(17)]) {
      await expectLater(
        store.save(PointCloudSnapshot(bytes, {}), complete: true),
        throwsFormatException,
      );
    }
    expect(await store.list(), isEmpty);
  });

  test(
    'unfinished writes and malformed metadata do not hide valid scans',
    () async {
      final saved = await store.save(
        PointCloudSnapshot(cloud(), {}),
        complete: true,
      );
      await Directory('${directory.path}/.interrupted.pending').create();
      final broken = Directory('${directory.path}/123-4');
      await broken.create();
      await File('${broken.path}/record.json').writeAsString('{');
      expect((await store.list()).single.id, saved.id);
    },
  );

  test('truncated point payload is rejected on read', () async {
    final saved = await store.save(
      PointCloudSnapshot(cloud(), {}),
      complete: true,
    );
    await File(
      '${directory.path}/${saved.id}/points.gz',
    ).writeAsBytes(gzip.encode([1, 2, 3]));
    await expectLater(store.read(saved), throwsFormatException);
  });

  test('invalid coordinates and directory traversal are rejected', () async {
    final data = ByteData.sublistView(cloud())
      ..setFloat32(0, double.nan, Endian.little);
    final saved = await store.save(
      PointCloudSnapshot(data.buffer.asUint8List(), {}),
      complete: true,
    );
    await expectLater(store.read(saved), throwsFormatException);
    await expectLater(
      store.delete(
        ScanRecord(
          id: '../outside',
          created: DateTime.now(),
          pointCount: 1,
          complete: true,
        ),
      ),
      throwsFormatException,
    );
  });

  test('export is isolated from subsequent world resets', () {
    final world = VisionWorldController();
    world.restore(PointCloudSnapshot(cloud(), {'type': 'state', 'pose': null}));
    final exported = world.exportPoints();
    world.reset();
    expect(exported.points, cloud());
    expect(world.exportPoints().pointCount, 0);
  });
}
