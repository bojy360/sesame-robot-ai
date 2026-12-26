import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';
import 'art_gallery.dart';
import 'art_pack.dart';

/// Encoded built-in gallery, computed lazily once per run.
EncodedArtPack? _cachedPack;

EncodedArtPack builtInArtPack() => _cachedPack ??= encodeArtPack(
  version: artPackVersion,
  artworks: artGallery,
);

/// 84 raw bytes -> 112 base64 chars, keeping the JSON request under 170 bytes
/// (well below the 180-byte BLE single-write limit).
const artChunkBytes = 84;

enum ArtSyncPhase { idle, checking, syncing, synced, failed }

/// Tracks the live sync progress of the built-in 16x16 pixel art gallery to
/// the connected robot, so the Robot Info page can show status and progress.
class ArtSync extends ChangeNotifier {
  ArtSync._();

  static final shared = ArtSync._();

  ArtSyncPhase _phase = ArtSyncPhase.idle;
  double _progress = 0;
  int _syncedCount = 0;
  String? _error;

  ArtSyncPhase get phase => _phase;
  double get progress => _progress;
  int get syncedCount => _syncedCount;
  String? get error => _error;
  bool get busy =>
      _phase == ArtSyncPhase.checking || _phase == ArtSyncPhase.syncing;

  String get statusLabel => switch (_phase) {
    ArtSyncPhase.idle => '待同步',
    ArtSyncPhase.checking => '检查中…',
    ArtSyncPhase.syncing => '同步中 ${(_progress * 100).round()}%',
    ArtSyncPhase.synced => '已就绪',
    ArtSyncPhase.failed => '同步失败',
  };

  void reset() {
    if (_phase == ArtSyncPhase.idle &&
        _progress == 0 &&
        _syncedCount == 0 &&
        _error == null) {
      return;
    }
    _phase = ArtSyncPhase.idle;
    _progress = 0;
    _syncedCount = 0;
    _error = null;
    notifyListeners();
  }

  /// Checks whether the robot already has the latest built-in art pack and
  /// uploads it if needed, reporting progress along the way.
  Future<bool> syncIfNeeded(
    BleRobotController ble, {
    EncodedArtPack? pack,
  }) async {
    if (!ble.connected || !ble.supportsArt || busy) return false;
    final target = pack ?? builtInArtPack();
    _phase = ArtSyncPhase.checking;
    _progress = 0;
    _error = null;
    notifyListeners();

    try {
      final current = await ble.artInfo();
      if (current.version == target.version &&
          current.count == target.count &&
          current.crc == target.crc32) {
        _phase = ArtSyncPhase.synced;
        _syncedCount = current.count;
        _progress = 1;
        notifyListeners();
        return false;
      }

      _phase = ArtSyncPhase.syncing;
      _progress = 0;
      notifyListeners();

      await ble.artBegin(size: target.bytes.length, crc: target.crc32);
      final total = target.bytes.length;
      for (var at = 0; at < total; at += artChunkBytes) {
        if (!ble.connected) {
          throw StateError('蓝牙已断开');
        }
        final end = at + artChunkBytes > total ? total : at + artChunkBytes;
        await ble.artWrite(offset: at, bytes: target.bytes.sublist(at, end));
        _progress = end / total;
        notifyListeners();
      }
      if (!ble.connected) throw StateError('蓝牙已断开');
      await ble.artCommit();
      _phase = ArtSyncPhase.synced;
      _syncedCount = target.count;
      _progress = 1;
      notifyListeners();
      debugPrint(
        'Art sync complete: v${target.version}, ${target.count} artworks, '
        '${target.bytes.length} bytes',
      );
      return true;
    } catch (error) {
      _phase = ArtSyncPhase.failed;
      _error = error is StateError ? error.message : '$error';
      notifyListeners();
      debugPrint('Art sync failed: $error');
      return false;
    }
  }
}

/// Checks whether the connected colour-screen robot already has the latest
/// built-in pixel art gallery; if not, uploads it silently in chunks and
/// commits it atomically. Returns `true` when a sync was performed.
Future<bool> syncArtPackIfNeeded(
  BleRobotController ble, {
  EncodedArtPack? pack,
}) => ArtSync.shared.syncIfNeeded(ble, pack: pack);
