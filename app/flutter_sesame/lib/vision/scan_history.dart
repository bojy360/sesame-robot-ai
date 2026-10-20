import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Lossless source points: little-endian xyz float32 followed by RGBA bytes.
class PointCloudSnapshot {
  PointCloudSnapshot(this.points, this.state);
  final Uint8List points;
  final Map<String, dynamic> state;
  int get pointCount => points.length ~/ 16;
}

class ScanRecord {
  ScanRecord({
    required this.id,
    required this.created,
    required this.pointCount,
    required this.complete,
  });
  final String id;
  final DateTime created;
  final int pointCount;
  final bool complete;

  Map<String, Object> toJson() => {
    'version': 1,
    'id': id,
    'created': created.toUtc().toIso8601String(),
    'pointCount': pointCount,
    'complete': complete,
  };
  factory ScanRecord.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final count = json['pointCount'] as int;
    if (json['version'] != 1 ||
        !RegExp(r'^\d+-\d+$').hasMatch(id) ||
        count <= 0 ||
        count > 1500000) {
      throw const FormatException('点云记录无效');
    }
    return ScanRecord(
      id: id,
      created: DateTime.parse(json['created'] as String),
      pointCount: count,
      complete: json['complete'] as bool,
    );
  }
}

class ScanHistoryStore {
  ScanHistoryStore({this.directory});
  static final shared = ScanHistoryStore();
  final Directory? directory;
  static int _serial = 0;
  Future<Directory> _root() async {
    final root =
        directory ??
        Directory(
          '${(await getApplicationSupportDirectory()).path}/vision_scans',
        );
    await root.create(recursive: true);
    return root;
  }

  Future<ScanRecord> save(
    PointCloudSnapshot snapshot, {
    required bool complete,
  }) async {
    if (snapshot.pointCount == 0 ||
        snapshot.points.length % 16 != 0 ||
        snapshot.pointCount > 1500000) {
      throw const FormatException('没有可保存的点云');
    }
    final now = DateTime.now();
    final record = ScanRecord(
      id: '${now.microsecondsSinceEpoch}-${_serial++}',
      created: now,
      pointCount: snapshot.pointCount,
      complete: complete,
    );
    final root = await _root();
    final pending = Directory('${root.path}/.${record.id}.pending');
    await pending.create();
    try {
      final bytes = snapshot.points;
      final compressed = await Isolate.run(() => gzip.encode(bytes));
      await File(
        '${pending.path}/points.gz',
      ).writeAsBytes(compressed, flush: true);
      await File('${pending.path}/record.json').writeAsString(
        jsonEncode({...record.toJson(), 'state': snapshot.state}),
        flush: true,
      );
      await pending.rename('${root.path}/${record.id}');
      return record;
    } catch (_) {
      if (await pending.exists()) await pending.delete(recursive: true);
      rethrow;
    }
  }

  Future<List<ScanRecord>> list() async {
    final root = await _root();
    final records = <ScanRecord>[];
    await for (final entry in root.list()) {
      if (entry is! Directory ||
          entry.path.split(Platform.pathSeparator).last.startsWith('.')) {
        continue;
      }
      try {
        final record = ScanRecord.fromJson(
          jsonDecode(await File('${entry.path}/record.json').readAsString())
              as Map<String, dynamic>,
        );
        if (entry.path.split(Platform.pathSeparator).last != record.id) {
          continue;
        }
        if (await File('${entry.path}/points.gz').exists()) records.add(record);
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      } on TypeError {
        continue;
      }
    }
    records.sort((a, b) => b.created.compareTo(a.created));
    return records;
  }

  Future<PointCloudSnapshot> read(ScanRecord record) async {
    _validateId(record.id);
    final root = await _root();
    final metadata =
        jsonDecode(
              await File(
                '${root.path}/${record.id}/record.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    final actual = ScanRecord.fromJson(metadata);
    final compressed = await File(
      '${root.path}/${record.id}/points.gz',
    ).readAsBytes();
    final points = await Isolate.run(
      () => Uint8List.fromList(gzip.decode(compressed)),
    );
    if (actual.id != record.id || points.length != actual.pointCount * 16) {
      throw const FormatException('点云文件损坏');
    }
    final values = ByteData.sublistView(points);
    for (var offset = 0; offset < points.length; offset += 16) {
      for (var axis = 0; axis < 3; axis++) {
        if (!values.getFloat32(offset + axis * 4, Endian.little).isFinite) {
          throw const FormatException('点云坐标无效');
        }
      }
    }
    return PointCloudSnapshot(
      points,
      metadata['state'] as Map<String, dynamic>,
    );
  }

  Future<void> delete(ScanRecord record) async {
    _validateId(record.id);
    final root = await _root();
    final directory = Directory('${root.path}/${record.id}');
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  void _validateId(String id) {
    if (!RegExp(r'^\d+-\d+$').hasMatch(id)) {
      throw const FormatException('点云记录无效');
    }
  }
}
