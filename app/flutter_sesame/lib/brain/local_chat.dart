import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import 'local_model.dart';

export 'local_model.dart' show LlmStats, modelDisplayName, modelSizeBytes;

/// Persona for the chat test.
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

/// Chat with the shared on-device model, timing every reply, for judging
/// whether the phone can run the robot's local "inner voice".
class LocalChat extends ChangeNotifier {
  LocalChat({LocalModel? model}) : model = model ?? LocalModel.shared {
    this.model.addListener(notifyListeners);
  }

  final LocalModel model;
  ChatSession? _session;
  int _sessionGeneration = -1;
  bool _acquired = false;
  bool _generating = false;

  bool thinking = false;
  String? error;
  final messages = <LocalChatMessage>[];

  LlmStatus get status {
    if (_generating) return LlmStatus.generating;
    return switch (model.status) {
      ModelStatus.idle => LlmStatus.idle,
      ModelStatus.downloading => LlmStatus.downloading,
      ModelStatus.loading => LlmStatus.loading,
      ModelStatus.ready => LlmStatus.ready,
      ModelStatus.failed => LlmStatus.failed,
    };
  }

  /// Downloads the model if needed and loads it.
  Future<void> load() {
    if (_acquired) return model.ensureLoaded();
    _acquired = true;
    return model.acquire();
  }

  void setThinking(bool value) {
    thinking = value;
    notifyListeners();
  }

  Future<void> send(String text) async {
    if (status != LlmStatus.ready) return;
    final reply = LocalChatMessage.robot();
    messages
      ..add(LocalChatMessage.user(text))
      ..add(reply);
    _generating = true;
    notifyListeners();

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
      await model.run((engine) async {
        clock.reset();
        // A reload (e.g. CPU ↔ GPU) replaces the engine; start over.
        if (_session == null || _sessionGeneration != model.generation) {
          _session = ChatSession(engine, systemPrompt: _systemPrompt);
          _sessionGeneration = model.generation;
        }
        await for (final chunk in _session!.create(
          [LlamaTextContent(text)],
          params: params,
          enableThinking: thinking,
        )) {
          usage = chunk.usage ?? usage;
          if (chunk.choices.isEmpty) continue;
          final delta = chunk.choices.first.delta;
          final content = delta.content;
          final thought = delta.thinking;
          if ((content?.isNotEmpty ?? false) ||
              (thought?.isNotEmpty ?? false)) {
            firstToken ??= clock.elapsed;
          }
          if (content != null) reply.content += content;
          if (thought != null) reply.thinking += thought;
          notifyListeners();
        }
      });
    } catch (e) {
      if (!reply.cancelled) {
        error = LocalModel.describeError(e);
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
    _generating = false;
    notifyListeners();
  }

  void stop() {
    if (!_generating) return;
    if (messages.isNotEmpty) messages.last.cancelled = true;
    model.cancelGeneration();
  }

  void clearConversation() {
    if (_generating) return;
    messages.clear();
    _session?.reset();
    notifyListeners();
  }

  void clearError() => error = null;

  @override
  void dispose() {
    stop();
    model.removeListener(notifyListeners);
    if (_acquired) model.release();
    super.dispose();
  }
}
