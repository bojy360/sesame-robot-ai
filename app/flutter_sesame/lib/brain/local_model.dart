import 'package:flutter/foundation.dart';

import '../chat/chat_view.dart' show ChatStats;

const modelDisplayName = 'Qwen3-1.7B · Q4_K_M';
const modelSizeBytes = 1107409472;

enum ModelStatus { idle, downloading, loading, ready, failed }

/// Timings of one generation.
typedef LlmStats = ChatStats;

/// Stub for the removed on-device LLM runtime (`llamadart` removed to keep
/// the consumer App package lightweight).
class LocalModel extends ChangeNotifier {
  LocalModel._();

  static final shared = LocalModel._();

  ModelStatus status = ModelStatus.idle;
  String? error;
  double? downloadProgress;
  int downloadedBytes = 0;
  bool useGpu = false;
  Duration? loadTime;
  int generation = 0;

  bool get isReady => false;

  Future<bool> isDownloaded() async => false;

  Future<void> acquire() => ensureLoaded();

  void release() {
    if (status != ModelStatus.idle) {
      status = ModelStatus.idle;
      notifyListeners();
    }
  }

  Future<void> ensureLoaded() async {
    error = '本地模型功能已移除';
    status = ModelStatus.failed;
    notifyListeners();
  }

  void cancelDownload() {}

  Future<void> setUseGpu(bool value) async {
    useGpu = value;
    notifyListeners();
  }

  Future<T> run<T>(Future<T> Function(Object engine) body) async {
    throw StateError('本地模型功能已移除');
  }

  void cancelGeneration() {}

  static String describeError(Object e) => switch (e) {
    StateError() => e.message,
    _ => '$e',
  };
}
