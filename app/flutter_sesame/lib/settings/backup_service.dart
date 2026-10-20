import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../cloud/deepseek_budget.dart';
import '../data/app_database.dart';
import '../memory/mind_store.dart';
import '../paint/paint_scheme.dart';
import '../toolbox/mini_app.dart';

class BackupFile {
  const BackupFile({
    required this.path,
    required this.fileName,
    required this.modifiedAt,
    required this.sizeBytes,
  });

  final String path;
  final String fileName;
  final DateTime modifiedAt;
  final int sizeBytes;
}

enum BaiduShareResult { opened, notInstalled, unsupported }

/// Backups of the robot's memory (MindStore JSON plus the brain's run log,
/// DeepSeek budget settings, the paint job and the 工具箱 apps; never the API key or model files):
/// manual export/import, automatic backups kept in a public folder that
/// survives uninstalling (Android: Documents/小蛛机器人, the newest 5), and
/// handing a backup to the Baidu Netdisk app.
class BackupService extends ChangeNotifier {
  BackupService._();

  static final shared = BackupService._();

  static const maxAutoBackups = 5;
  static const folderName = '小蛛机器人';

  /// Automatic backups run at most this often.
  static const autoInterval = Duration(hours: 6);
  static const _channel = MethodChannel('sesame/backup');

  final _store = MindStore.shared;
  final _db = AppDatabase.shared;

  bool? _autoEnabled;
  DateTime? lastAutoBackupAt;

  bool get _android => !kIsWeb && Platform.isAndroid;

  // --- Content -------------------------------------------------------------

  Future<Map<String, Object?>> build() async {
    await _store.init();
    final budget = DeepSeekBudget.shared;
    await budget.load();
    return {
      ..._store.toJson(),
      'brainRuns': [for (final r in await _db.allRuns()) r.toRow()],
      'deepseekBudget': {
        'dailyLimit': budget.dailyLimit,
        'minGapMinutes': budget.minGapMinutes,
      },
      'paint': PaintStore.shared.value.toJson(),
      'toolbox': await _toolbox(),
    };
  }

  Future<void> restore(Map<String, dynamic> json) async {
    await _store.init();
    await _store.importBackup(json);
    final runs = json['brainRuns'];
    if (runs is List) {
      await _db.replaceRuns([
        for (final row in runs)
          if (row is Map)
            BrainRun.fromRow({...Map<String, Object?>.from(row), 'id': null}),
      ]);
    }
    final budget = json['deepseekBudget'];
    if (budget is Map) {
      final shared = DeepSeekBudget.shared;
      if (budget['dailyLimit'] is int) {
        await shared.setDailyLimit(budget['dailyLimit'] as int);
      }
      if (budget['minGapMinutes'] is int) {
        await shared.setMinGapMinutes(budget['minGapMinutes'] as int);
      }
    }
    final paint = json['paint'];
    if (paint is Map) {
      await PaintStore.shared.save(PaintScheme.fromJson(paint));
    }
    final toolbox = json['toolbox'];
    if (toolbox is List) await MiniAppStore.shared.replaceAll(toolbox);
  }

  Future<List<Map<String, Object?>>> _toolbox() async {
    await MiniAppStore.shared.load();
    return MiniAppStore.shared.toJson();
  }

  Future<({String fileName, Uint8List bytes})> _prepare(String prefix) async {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final name =
        '${prefix}_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}.json';
    return (
      fileName: name,
      bytes: Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent(' ').convert(await build())),
      ),
    );
  }

  Future<void> _restoreBytes(Uint8List bytes) async {
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! Map<String, dynamic>) {
      throw const FormatException('文件内容不正确');
    }
    await restore(json);
  }

  // --- Manual --------------------------------------------------------------

  /// Returns the saved file name, or null when cancelled.
  Future<String?> exportToFile() async {
    final file = await _prepare('小蛛记忆备份');
    final uri = await FilePicker.saveFile(
      dialogTitle: '导出小蛛的记忆',
      fileName: file.fileName,
      bytes: file.bytes,
      mimeType: 'application/json',
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    return uri == null ? null : file.fileName;
  }

  /// Returns false when cancelled.
  Future<bool> importFromFile() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: '选择小蛛的记忆备份',
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (files.isEmpty) return false;
    await _restoreBytes(await files.first.readAsBytes());
    return true;
  }

  // --- Automatic -----------------------------------------------------------

  Future<bool> isAutoEnabled() async =>
      _autoEnabled ??= await _db.setting('auto_backup') == '1';

  /// The last value [isAutoEnabled] read or [setAutoEnabled] set.
  bool get autoEnabled => _autoEnabled ?? false;

  Future<DateTime?> lastAutoBackup() async =>
      lastAutoBackupAt ??
      DateTime.tryParse(await _db.setting('auto_backup_at') ?? '');

  Future<void> setAutoEnabled(bool value) async {
    _autoEnabled = value;
    await _db.setSetting('auto_backup', value ? '1' : '0');
    notifyListeners();
    if (value) await writeAutoBackup();
  }

  /// Backs up when enabled and the last automatic backup is old enough.
  /// Failures never get in the way of anything else.
  Future<void> maybeAutoBackup() async {
    try {
      if (!await isAutoEnabled()) return;
      final last = await lastAutoBackup();
      if (last != null && DateTime.now().difference(last) < autoInterval) {
        return;
      }
      await writeAutoBackup();
    } catch (e) {
      debugPrint('BackupService: automatic backup failed: $e');
    }
  }

  /// Writes an automatic backup now and keeps only the newest few.
  Future<String> writeAutoBackup() async {
    final file = await _prepare('自动备份');
    String path;
    if (_android) {
      path =
          await _channel.invokeMethod<String>('write', {
            'fileName': file.fileName,
            'bytes': file.bytes,
          }) ??
          '';
    } else {
      final dir = await _localFolder();
      final out = File('${dir.path}/${file.fileName}');
      await out.writeAsBytes(file.bytes, flush: true);
      path = out.path;
    }
    lastAutoBackupAt = DateTime.now();
    await _db.setSetting('auto_backup_at', lastAutoBackupAt!.toIso8601String());
    await _prune();
    notifyListeners();
    return path;
  }

  Future<List<BackupFile>> listAutoBackups() async {
    if (_android) {
      final raw =
          await _channel.invokeMethod<List<dynamic>>('list') ?? const [];
      return [
        for (final item in raw)
          if (item is Map)
            BackupFile(
              path: item['path'] as String? ?? '',
              fileName: item['fileName'] as String? ?? '',
              modifiedAt: DateTime.fromMillisecondsSinceEpoch(
                (item['modifiedAtMs'] as num?)?.toInt() ?? 0,
              ),
              sizeBytes: (item['sizeBytes'] as num?)?.toInt() ?? 0,
            ),
      ];
    }
    final dir = await _localFolder();
    final files = dir.listSync().whereType<File>().where(
      (f) => f.path.endsWith('.json'),
    );
    return [
      for (final f in files)
        BackupFile(
          path: f.path,
          fileName: f.uri.pathSegments.last,
          modifiedAt: f.lastModifiedSync(),
          sizeBytes: f.lengthSync(),
        ),
    ]..sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
  }

  Future<void> restoreAutoBackup(BackupFile file) async {
    final bytes = _android
        ? await _channel.invokeMethod<Uint8List>('read', {'path': file.path})
        : await File(file.path).readAsBytes();
    if (bytes == null) throw const FormatException('无法读取备份文件');
    await _restoreBytes(bytes);
  }

  Future<String> autoBackupFolder() async => _android
      ? await _channel.invokeMethod<String>('getDirectory') ?? folderName
      : (await _localFolder()).path;

  Future<void> _prune() async {
    final files = (await listAutoBackups())
        .where((f) => f.fileName.startsWith('自动备份'))
        .toList();
    for (final old in files.skip(maxAutoBackups)) {
      if (_android) {
        await _channel.invokeMethod<void>('delete', {'path': old.path});
      } else {
        await File(old.path).delete();
      }
    }
  }

  Future<Directory> _localFolder() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/$folderName');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  // --- Baidu Netdisk -------------------------------------------------------

  /// Writes a backup into the cache and hands it to the Baidu Netdisk app,
  /// where the owner picks the folder to upload to.
  Future<BaiduShareResult> shareToBaidu() async {
    if (!_android) return BaiduShareResult.unsupported;
    final file = await _prepare('小蛛记忆备份');
    final temp = File(
      '${(await getTemporaryDirectory()).path}/${file.fileName}',
    );
    await temp.writeAsBytes(file.bytes, flush: true);
    final status = await _channel.invokeMethod<String>('shareToBaidu', {
      'path': temp.path,
    });
    return status == 'opened'
        ? BaiduShareResult.opened
        : BaiduShareResult.notInstalled;
  }

  Future<void> openBaiduStore() =>
      _channel.invokeMethod<void>('openBaiduStore');
}
