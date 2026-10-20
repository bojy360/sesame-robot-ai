import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/app_database.dart';

/// A small H5 app made in the agent chat: one self-contained HTML page
/// kept in the 工具箱.
class MiniApp {
  const MiniApp({
    required this.id,
    required this.name,
    required this.icon,
    required this.html,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;

  /// One emoji.
  final String icon;
  final String html;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Each app gets an origin of its own, so its `localStorage` is its own.
  String get baseUrl => 'https://$id.toolbox.sesame/';

  MiniApp copyWith({String? name, String? icon, String? html}) => MiniApp(
    id: id,
    name: name ?? this.name,
    icon: icon ?? this.icon,
    html: html ?? this.html,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'icon': icon,
    'html': html,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static MiniApp? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'], html = json['html'];
    if (id is! String || name is! String || html is! String) return null;
    DateTime time(Object? ms) =>
        ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : DateTime.now();
    return MiniApp(
      id: id,
      name: name,
      icon: json['icon'] is String ? json['icon'] as String : '🧩',
      html: html,
      createdAt: time(json['createdAt']),
      updatedAt: time(json['updatedAt']),
    );
  }
}

/// The 工具箱's apps, oldest first, saved in the app database.
class MiniAppStore extends ChangeNotifier {
  MiniAppStore({AppDatabase? db}) : _db = db ?? AppDatabase.shared;

  /// Keeps the apps only in memory (widget tests).
  MiniAppStore.inMemory() : _db = null;

  static final shared = MiniAppStore();

  static const _key = 'toolbox_apps';

  /// Upper limits, so one bad reply cannot fill the database.
  static const maxApps = 60;
  static const maxHtmlLength = 200000;

  final AppDatabase? _db;
  final _apps = <MiniApp>[];
  Future<void>? _loading;
  bool loaded = false;

  List<MiniApp> get apps => List.unmodifiable(_apps);

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _db?.setting(_key);
      if (raw != null) {
        _apps
          ..clear()
          ..addAll([
            for (final item in jsonDecode(raw) as List) ?MiniApp.fromJson(item),
          ]);
      }
    } catch (error) {
      debugPrint('Toolbox: $error');
    }
    loaded = true;
    notifyListeners();
  }

  MiniApp? byId(String? id) => _apps.where((a) => a.id == id).firstOrNull;

  /// Makes a new app; null when the 工具箱 is full.
  Future<MiniApp?> create({
    required String name,
    required String icon,
    required String html,
  }) async {
    await load();
    if (_apps.length >= maxApps) return null;
    final now = DateTime.now();
    final app = MiniApp(
      id: _newId(),
      name: name,
      icon: icon,
      html: html,
      createdAt: now,
      updatedAt: now,
    );
    _apps.add(app);
    await _save();
    return app;
  }

  /// Replaces the app with [app]'s id.
  Future<void> update(MiniApp app) async {
    await load();
    final index = _apps.indexWhere((a) => a.id == app.id);
    if (index < 0) return;
    _apps[index] = app;
    await _save();
  }

  Future<void> remove(String id) async {
    await load();
    _apps.removeWhere((a) => a.id == id);
    await _save();
  }

  List<Map<String, Object?>> toJson() => [for (final a in _apps) a.toJson()];

  /// Replaces every app (restoring a backup).
  Future<void> replaceAll(List<Object?> json) async {
    await load();
    _apps
      ..clear()
      ..addAll([for (final item in json) ?MiniApp.fromJson(item)]);
    await _save();
  }

  Future<void> _save() async {
    notifyListeners();
    await _db?.setSetting(_key, jsonEncode(toJson()));
  }

  final _random = Random();

  String _newId() {
    String id;
    do {
      id = 'a${_random.nextInt(1 << 32).toRadixString(36)}';
    } while (byId(id) != null);
    return id;
  }
}
