import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

/// Qwen3-1.7B, Q4_K_M quantisation, from ModelScope (reachable in China
/// without a proxy). Downloaded once into the app's support directory.
final _modelUrl = Uri.parse(
  'https://modelscope.cn/models/unsloth/Qwen3-1.7B-GGUF/resolve/master/'
  'Qwen3-1.7B-Q4_K_M.gguf',
);
const _modelFileName = 'Qwen3-1.7B-Q4_K_M.gguf';
const modelDisplayName = 'Qwen3-1.7B · Q4_K_M';
const modelSizeBytes = 1107409472;

enum ModelStatus { idle, downloading, loading, ready, failed }

/// Timings of one generation.
class LlmStats {
  const LlmStats({
    required this.promptTokens,
    required this.completionTokens,
    required this.firstToken,
    required this.total,
  });

  final int promptTokens;
  final int completionTokens;
  final Duration firstToken;
  final Duration total;

  /// Decode speed, measured after the first token.
  double get tokensPerSecond {
    final decode = total - firstToken;
    if (completionTokens <= 1 || decode.inMicroseconds <= 0) return 0;
    return (completionTokens - 1) / (decode.inMicroseconds / 1e6);
  }
}

/// The on-device Qwen3 model (llama.cpp via llamadart), shared by the chat
/// page and the shallow brain so it is only in memory once (~1.5 GB).
///
/// Users [acquire] it while they need it and [release] it after; the model
/// unloads when nobody holds it. Generations run one at a time through
/// [run].
class LocalModel extends ChangeNotifier {
  LocalModel._();

  static final shared = LocalModel._();

  LlamaEngine? _engine;
  ModelDownloadCancelToken? _downloadCancel;
  Future<void>? _loading;
  Future<void> _queue = Future.value();
  int _holders = 0;

  ModelStatus status = ModelStatus.idle;
  String? error;

  /// 0–1 while downloading; null when the size is not known yet.
  double? downloadProgress;
  int downloadedBytes = 0;

  bool useGpu = false;
  Duration? loadTime;

  /// Bumped on every (re)load, so chat sessions know to start over.
  int generation = 0;

  bool get isReady => status == ModelStatus.ready;

  Future<ModelLoadOptions> _options({ModelCachePolicy? policy}) async {
    final dir = await getApplicationSupportDirectory();
    return ModelLoadOptions(
      cacheDirectory: '${dir.path}/llm',
      cachePolicy: policy ?? ModelCachePolicy.preferCached,
      cancelToken: _downloadCancel,
    );
  }

  ModelSource get _source =>
      ModelSource.url(_modelUrl, fileName: _modelFileName);

  /// Whether the model file is already on the phone.
  Future<bool> isDownloaded() async {
    try {
      final options = await _options(policy: ModelCachePolicy.cacheOnly);
      await DefaultModelDownloadManager(
        defaultCacheDirectory: options.cacheDirectory,
      ).ensureModel(_source, options: options);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Registers a user and loads (downloading if needed) the model.
  Future<void> acquire() {
    _holders++;
    return ensureLoaded();
  }

  /// Unregisters a user; unloads the model when it was the last one.
  void release() {
    if (_holders == 0) return;
    _holders--;
    if (_holders == 0) {
      _downloadCancel?.cancel();
      unawaited(_serial(_unload));
    }
  }

  Future<void> ensureLoaded() {
    if (_engine != null) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    error = null;
    downloadProgress = null;
    downloadedBytes = 0;
    final cancel = _downloadCancel = ModelDownloadCancelToken();
    _set(ModelStatus.downloading);
    final engine = LlamaEngine(LlamaBackend());
    try {
      final options = await _options();
      final entry = await engine.modelDownloadManager.ensureModel(
        _source,
        options: options,
        onProgress: (progress) {
          downloadProgress = progress.fraction;
          downloadedBytes = progress.receivedBytes;
          notifyListeners();
        },
      );
      if (cancel.isCancelled) throw StateError('已取消下载');
      _set(ModelStatus.loading);
      final clock = Stopwatch()..start();
      await engine.loadModel(
        entry.filePath,
        modelParams: ModelParams(
          contextSize: 4096,
          gpuLayers: useGpu ? ModelParams.maxGpuLayers : 0,
          preferredBackend: useGpu ? GpuBackend.vulkan : GpuBackend.cpu,
        ),
      );
      if (_holders == 0) {
        await engine.dispose();
        _set(ModelStatus.idle);
        return;
      }
      loadTime = clock.elapsed;
      _engine = engine;
      generation++;
      _set(ModelStatus.ready);
    } catch (e) {
      await engine.dispose();
      error = cancel.isCancelled ? '已取消下载' : describeError(e);
      _set(ModelStatus.failed);
    } finally {
      if (identical(_downloadCancel, cancel)) _downloadCancel = null;
    }
  }

  void cancelDownload() => _downloadCancel?.cancel();

  /// Reloads the model on the other backend (CPU ↔ Vulkan GPU).
  Future<void> setUseGpu(bool value) async {
    if (useGpu == value) return;
    useGpu = value;
    notifyListeners();
    if (_engine == null) return;
    await _serial(_unload);
    await ensureLoaded();
  }

  /// Runs [body] with the loaded engine once earlier runs have finished.
  /// Throws when the model is not loaded.
  Future<T> run<T>(Future<T> Function(LlamaEngine engine) body) => _serial(() {
    final engine = _engine;
    if (engine == null) throw StateError('模型未加载');
    return body(engine);
  });

  Future<T> _serial<T>(Future<T> Function() body) {
    final result = _queue.then((_) => body());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  void cancelGeneration() => _engine?.cancelGeneration();

  Future<void> _unload() async {
    final engine = _engine;
    _engine = null;
    if (engine == null) return;
    await engine.dispose();
    _set(ModelStatus.idle);
  }

  void _set(ModelStatus value) {
    status = value;
    notifyListeners();
  }

  static String describeError(Object e) => switch (e) {
    LlamaException() => e.message,
    StateError() => e.message,
    _ => '$e',
  };
}
