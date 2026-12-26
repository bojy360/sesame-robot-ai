import 'dart:typed_data';

import 'package:flutter_sesame/art/art_pack.dart';
import 'package:flutter_sesame/ota/robot_ota.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeOtaTransport implements OtaTransport {
  _FakeOtaTransport({
    this.maxChunkBytes = 100,
    this.windowSize = 1024,
    Set<int>? dropPacketCalls,
    this.failCommit = false,
  }) : _dropPacketCalls = dropPacketCalls ?? {};

  @override
  final int maxChunkBytes;
  final int windowSize;
  final Set<int> _dropPacketCalls;
  final bool failCommit;

  int expectedSize = 0;
  int expectedCrc = 0;
  bool active = false;
  bool committed = false;
  bool aborted = false;
  int packetCalls = 0;
  int syncCalls = 0;
  final _buffer = BytesBuilder(copy: false);

  Uint8List get received => _buffer.toBytes();

  @override
  Future<int> begin({required int size, required int crc}) async {
    expectedSize = size;
    expectedCrc = crc;
    active = true;
    committed = false;
    aborted = false;
    _buffer.clear();
    return windowSize;
  }

  @override
  Future<void> writePacket(Uint8List packet) async {
    packetCalls++;
    if (_dropPacketCalls.remove(packetCalls)) return;
    if (!active || packet.length <= 4) return;
    final offset = ByteData.sublistView(packet).getUint32(0, Endian.little);
    // Mirror firmware OtaUpdater::WritePacket: sequential writes only.
    if (offset != _buffer.length) return;
    _buffer.add(packet.sublist(4));
  }

  @override
  Future<({int written, bool active})> sync() async {
    syncCalls++;
    return (written: _buffer.length, active: active);
  }

  @override
  Future<void> commit() async {
    if (failCommit) throw StateError('commit failed');
    final bytes = _buffer.toBytes();
    if (bytes.length != expectedSize) {
      throw StateError('size mismatch');
    }
    if (computeCrc32(bytes) != expectedCrc) {
      throw StateError('crc mismatch');
    }
    active = false;
    committed = true;
  }

  @override
  Future<void> abort() async {
    active = false;
    aborted = true;
  }
}

void main() {
  group('isNewerFirmware', () {
    test('detects newer major, minor, and patch versions', () {
      expect(isNewerFirmware('1.0.1', '1.0.0'), isTrue);
      expect(isNewerFirmware('1.1.0', '1.0.9'), isTrue);
      expect(isNewerFirmware('2.0.0', '1.9.9'), isTrue);
      expect(isNewerFirmware('v1.2.0', 'v1.1.5'), isTrue);
      expect(isNewerFirmware('1.2.0', '1.1.0-dirty'), isTrue);
    });

    test('returns false for equal, older, or non-semver versions', () {
      expect(isNewerFirmware('1.0.0', '1.0.0'), isFalse);
      expect(isNewerFirmware('1.0.0', '1.0.1'), isFalse);
      expect(isNewerFirmware('1.0.0', '2.0.0'), isFalse);
      expect(isNewerFirmware('1.0.0', '589da6a'), isFalse);
      expect(isNewerFirmware('1.0.0', null), isFalse);
      expect(isNewerFirmware('1.0.0', ''), isFalse);
      expect(isNewerFirmware('invalid', '1.0.0'), isFalse);
    });
  });

  group('RobotOtaUpdater', () {
    Uint8List sampleImage(int length) => Uint8List.fromList(
      List<int>.generate(length, (i) => (i * 37 + 13) & 0xff),
    );

    test('transfers image cleanly and commits with matching CRC32', () async {
      final image = sampleImage(3500);
      final transport = _FakeOtaTransport(maxChunkBytes: 200, windowSize: 1024);
      final updater = RobotOtaUpdater();

      final ok = await updater.start(
        image,
        transport,
        packetDelay: Duration.zero,
      );

      expect(ok, isTrue);
      expect(updater.phase, RobotOtaPhase.done);
      expect(updater.progress, 1.0);
      expect(transport.committed, isTrue);
      expect(transport.received, equals(image));
      updater.dispose();
    });

    test('recovers from dropped packets using ota.sync rewind', () async {
      final image = sampleImage(4096);
      // Drop packet #3 and #10; firmware will ignore subsequent out-of-order
      // packets in that window until ota.sync reports the real offset.
      final transport = _FakeOtaTransport(
        maxChunkBytes: 180,
        windowSize: 1024,
        dropPacketCalls: {3, 10},
      );
      final updater = RobotOtaUpdater();

      final ok = await updater.start(
        image,
        transport,
        packetDelay: Duration.zero,
      );

      expect(ok, isTrue);
      expect(updater.phase, RobotOtaPhase.done);
      expect(transport.committed, isTrue);
      expect(transport.received, equals(image));
      expect(transport.syncCalls, greaterThan(4));
      updater.dispose();
    });

    test('aborts and enters failed phase when commit fails', () async {
      final image = sampleImage(1500);
      final transport = _FakeOtaTransport(
        maxChunkBytes: 200,
        windowSize: 1024,
        failCommit: true,
      );
      final updater = RobotOtaUpdater();

      final ok = await updater.start(
        image,
        transport,
        packetDelay: Duration.zero,
      );

      expect(ok, isFalse);
      expect(updater.phase, RobotOtaPhase.failed);
      expect(updater.error, contains('commit failed'));
      expect(transport.aborted, isTrue);
      updater.dispose();
    });
  });
}
