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

/// Persona for the chat test. The robot's brain will later feed it state
/// snapshots instead of chat messages.
const _systemPrompt =
    '你是「小蛛」，一只住在桌面上的四足小机器人，性格像一只好奇又有点黏人的小动物。'
    '你能看见、会摆动作、会换表情，但不会说长篇大论。'
    '回答用口语化的中文，一到三句话，可以带一点小情绪和拟声词，'
    '不要说自己是 AI 或语言模型。';

enum LlmStatus { idle, downloading, loading, ready, generating, failed }

class LocalChatMessage {
  LocalChatMessage.user(this.content) : fromUser = true;
  LocalChatMessage.robot() : fromUser = false, content = '';

  final bool fromUser;
  String content;
  String thinking = '';

  /// Timings of a finished robot reply.
  LlmStats? stats;
  bool cancelled = false;
}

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

/// On-device Qwen3 chat via llama.cpp (llamadart): download, load, stream
/// replies and time them, for judging whether the phone can run the robot's
/// local "inner voice".
class LocalLlm extends ChangeNotifier {
  LlamaEngine? _engine;
  ChatSession? _session;
  ModelDownloadCancelToken? _downloadCancel;

  LlmStatus status = LlmStatus.idle;
  String? error;

  /// 0–1 while downloading; null when the size is not known yet.
  double? downloadProgress;
  int downloadedBytes = 0;

  bool useGpu = false;
  bool thinking = false;
  Duration? loadTime;
  final messages = <LocalChatMessage>[];

  bool get isReady =>
      status == LlmStatus.ready || status == LlmStatus.generating;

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

  /// Downloads the model if needed and loads it.
  Future<void> load() async {
    if (status == LlmStatus.downloading || status == LlmStatus.loading) return;
    await _unload();
    error = null;
    downloadProgress = null;
    downloadedBytes = 0;
    _downloadCancel = ModelDownloadCancelToken();
    _set(LlmStatus.downloading);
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
      _set(LlmStatus.loading);
      final clock = Stopwatch()..start();
      await engine.loadModel(
        entry.filePath,
        modelParams: ModelParams(
          contextSize: 4096,
          gpuLayers: useGpu ? ModelParams.maxGpuLayers : 0,
          preferredBackend: useGpu ? GpuBackend.vulkan : GpuBackend.cpu,
        ),
      );
      loadTime = clock.elapsed;
      _engine = engine;
      _session = ChatSession(engine, systemPrompt: _systemPrompt);
      _set(LlmStatus.ready);
    } catch (e) {
      await engine.dispose();
      error = _cancelled ? '已取消下载' : _describe(e);
      _set(LlmStatus.failed);
    } finally {
      _downloadCancel = null;
    }
  }

  bool get _cancelled => _downloadCancel?.isCancelled ?? false;

  void cancelDownload() => _downloadCancel?.cancel();

  /// Reloads the model on the other backend (CPU ↔ Vulkan GPU).
  Future<void> setUseGpu(bool value) async {
    if (useGpu == value) return;
    useGpu = value;
    notifyListeners();
    if (_engine != null) await load();
  }

  void setThinking(bool value) {
    thinking = value;
    notifyListeners();
  }

  Future<void> send(String text) async {
    final session = _session;
    if (session == null || status != LlmStatus.ready) return;
    final reply = LocalChatMessage.robot();
    messages
      ..add(LocalChatMessage.user(text))
      ..add(reply);
    _set(LlmStatus.generating);

    final clock = Stopwatch()..start();
    Duration? firstToken;
    LlamaGenerationUsage? usage;
    // Qwen3's recommended sampling for each mode.
    final params = thinking
        ? const GenerationParams(
            maxTokens: 1024,
            temp: 0.6,
            topP: 0.95,
            topK: 20,
            penalty: 1.0,
          )
        : const GenerationParams(
            maxTokens: 256,
            temp: 0.7,
            topP: 0.8,
            topK: 20,
            penalty: 1.0,
            presencePenalty: 1.5,
          );
    try {
      await for (final chunk in session.create(
        [LlamaTextContent(text)],
        params: params,
        enableThinking: thinking,
      )) {
        usage = chunk.usage ?? usage;
        if (chunk.choices.isEmpty) continue;
        final delta = chunk.choices.first.delta;
        final content = delta.content;
        final thought = delta.thinking;
        if ((content?.isNotEmpty ?? false) || (thought?.isNotEmpty ?? false)) {
          firstToken ??= clock.elapsed;
        }
        if (content != null) reply.content += content;
        if (thought != null) reply.thinking += thought;
        notifyListeners();
      }
    } catch (e) {
      if (!reply.cancelled) {
        error = _describe(e);
        if (reply.content.isEmpty) reply.content = '（生成失败）';
      }
    }
    clock.stop();
    reply.content = reply.content.trim();
    reply.thinking = reply.thinking.trim();
    reply.stats = LlmStats(
      promptTokens: usage?.promptTokens ?? 0,
      completionTokens: usage?.completionTokens ?? 0,
      firstToken: usage?.timeToFirstToken ?? firstToken ?? clock.elapsed,
      total: usage?.duration ?? clock.elapsed,
    );
    if (status == LlmStatus.generating) _set(LlmStatus.ready);
  }

  void stop() {
    if (status != LlmStatus.generating) return;
    if (messages.isNotEmpty) messages.last.cancelled = true;
    _engine?.cancelGeneration();
  }

  void clearConversation() {
    if (status == LlmStatus.generating) return;
    messages.clear();
    _session?.reset();
    notifyListeners();
  }

  void clearError() => error = null;

  Future<void> _unload() async {
    final engine = _engine;
    _engine = null;
    _session = null;
    if (engine != null) await engine.dispose();
  }

  void _set(LlmStatus value) {
    status = value;
    notifyListeners();
  }

  static String _describe(Object e) => e is LlamaException ? e.message : '$e';

  @override
  void dispose() {
    _downloadCancel?.cancel();
    _engine?.cancelGeneration();
    unawaited(_unload());
    super.dispose();
  }
}
