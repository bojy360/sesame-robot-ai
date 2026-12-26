import 'dart:typed_data';

import 'package:flutter_sesame/art/art_gallery.dart';
import 'package:flutter_sesame/art/art_pack.dart';
import 'package:flutter_sesame/art/art_sync.dart';
import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeArtBle extends BleRobotController {
  int storedVersion = 0;
  int storedCount = 0;
  int storedCrc = 0;
  final uploaded = BytesBuilder(copy: false);
  int beginCalls = 0;
  int commitCalls = 0;

  @override
  bool get connected => true;

  @override
  bool get supportsArt => true;

  @override
  Future<({int version, int count, int crc})> artInfo() async =>
      (version: storedVersion, count: storedCount, crc: storedCrc);

  @override
  Future<void> artBegin({required int size, required int crc}) async {
    beginCalls++;
    uploaded.clear();
  }

  @override
  Future<void> artWrite({required int offset, required Uint8List bytes}) async {
    expect(offset, uploaded.length);
    uploaded.add(bytes);
  }

  @override
  Future<void> artCommit() async {
    commitCalls++;
    final raw = uploaded.toBytes();
    final view = ByteData.sublistView(raw);
    storedVersion = view.getUint32(4, Endian.little);
    storedCrc = view.getUint32(8, Endian.little);
    storedCount = raw[12];
  }
}

void main() {
  test('gallery has 50 unique, valid 16x16 artworks', () {
    expect(artGallery, hasLength(50));
    final names = <String>{};
    for (final art in artGallery) {
      expect(names.add(art.name), isTrue, reason: 'duplicate: ${art.name}');
      expect(art.rows, hasLength(16), reason: art.name);
      for (var y = 0; y < 16; y++) {
        expect(art.rows[y], hasLength(16), reason: '${art.name} row $y');
      }
    }
  });

  test('encodes SART v1 binary with valid header, CRC32 and offsets', () {
    final pack = encodeArtPack(version: artPackVersion, artworks: artGallery);
    expect(pack.count, 50);
    expect(pack.bytes.length, lessThan(32 * 1024));
    expect(String.fromCharCodes(pack.bytes.sublist(0, 4)), 'SART');

    final view = ByteData.sublistView(pack.bytes);
    expect(view.getUint32(4, Endian.little), artPackVersion);
    expect(view.getUint32(8, Endian.little), pack.crc32);
    expect(computeCrc32(pack.bytes, 16), pack.crc32);
    expect(pack.bytes[12], 50);
    expect(pack.bytes[13], artPalette.length);

    final tableStart = 16 + artPalette.length * 3;
    final dataStart = tableStart + 50 * 4;
    for (var i = 0; i < 50; i++) {
      final offset = view.getUint32(tableStart + i * 4, Endian.little);
      expect(offset, greaterThanOrEqualTo(dataStart));
      expect(offset, lessThan(pack.bytes.length));
      final strokeCount = pack.bytes[offset + 1];
      expect(strokeCount, greaterThan(0));
    }
  });

  test('syncArtPackIfNeeded uploads once and skips when up to date', () async {
    ArtSync.shared.reset();
    final ble = _FakeArtBle();
    final pack = encodeArtPack(version: artPackVersion, artworks: artGallery);

    expect(await syncArtPackIfNeeded(ble, pack: pack), isTrue);
    expect(ArtSync.shared.phase, ArtSyncPhase.synced);
    expect(ArtSync.shared.syncedCount, 50);
    expect(ArtSync.shared.progress, 1);
    expect(ble.beginCalls, 1);
    expect(ble.commitCalls, 1);
    expect(ble.uploaded.toBytes(), pack.bytes);

    // Second connect sees matching version + CRC and skips upload.
    expect(await syncArtPackIfNeeded(ble, pack: pack), isFalse);
    expect(ble.beginCalls, 1);
    expect(ble.commitCalls, 1);
  });
}
