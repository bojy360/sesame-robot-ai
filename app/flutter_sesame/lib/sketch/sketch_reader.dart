import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import '../brain/local_model.dart';
import '../chat/chat_view.dart' show ChatStats;
import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';

/// Which model reads the drawing.
enum SketchEngine { local, deepSeek }

/// Asks a model what a pixel drawing shows. Both models get the same
/// character grid ([PixelSketch.toPrompt]), so their answers compare
/// directly: the on-device Qwen3 is text-only anyway.
///
/// The local model is held only while a reading runs; it stays loaded
/// afterwards if the shallow brain or the chat test also holds it.
class SketchReader extends ChangeNotifier {
  SketchReader({LocalModel? model, DeepSeekService? deepSeek})
    : model = model ?? LocalModel.shared,
      _deepSeek = deepSeek ?? DeepSeekService() {
    this.model.addListener(notifyListeners);
  }

  final LocalModel model;
  final DeepSeekService _deepSeek;
  CancelToken? _cancel;

  SketchEngine engine = SketchEngine.local;
  bool thinking = false;
  bool busy = false;
  bool _cancelled = false;
  String answer = '';
  String thought = '';
  String? error;
  ChatStats? stats;

  /// The engine that produced the current answer.
  SketchEngine? answeredBy;

  void setEngine(SketchEngine value) {
    if (busy) return;
    engine = value;
    notifyListeners();
  }

  void setThinking(bool value) {
    thinking = value;
    notifyListeners();
  }

  /// Reads [prompt] with [engine]; DeepSeek needs [apiKey].
  Future<void> read(String prompt, {String? apiKey}) async {
    if (busy) return;
    busy = true;
    _cancelled = false;
    answer = '';
    thought = '';
    error = null;
    stats = null;
    answeredBy = engine;
    notifyListeners();

    final clock = Stopwatch()..start();
    try {
      final usage = switch (engine) {
        SketchEngine.local => await _readLocal(prompt, clock),
        SketchEngine.deepSeek => await _readDeepSeek(prompt, apiKey!, clock),
      };
      _finish(clock, usage);
    } catch (e) {
      if (!_cancelled) {
        error = engine == SketchEngine.local
            ? LocalModel.describeError(e)
            : DeepSeekService.describeError(e);
      }
      _finish(clock, null);
    }
    if (engine == SketchEngine.deepSeek) {
      await DeepSeekBudget.shared.record(
        kind: 'deep_sketch',
        status: _cancelled
            ? 'cancelled'
            : error != null
            ? 'failed'
            : 'ok',
        trigger: '主人画了一幅像素画',
        result: error ?? answer,
        promptTokens: stats?.promptTokens ?? 0,
        completionTokens: stats?.completionTokens ?? 0,
        durationMs: clock.elapsedMilliseconds,
      );
    }
  }

  /// Returns (prompt tokens, completion tokens, time to first token).
  Future<(int, int, Duration?)?> _readLocal(
    String prompt,
    Stopwatch clock,
  ) async {
    LlamaGenerationUsage? usage;
    Duration? firstToken;
    await model.acquire();
    try {
      if (_cancelled) return null;
      if (!model.isReady) throw StateError(model.error ?? '模型未加载');
      // Qwen3's recommended sampling for each mode.
      final params = thinking
          ? const GenerationParams(
              maxTokens: 1536,
              temp: 0.6,
              topP: 0.95,
              topK: 20,
              penalty: 1.0,
            )
          : const GenerationParams(
              maxTokens: 160,
              temp: 0.7,
              topP: 0.8,
              topK: 20,
              penalty: 1.0,
            );
      await model.run((engine) async {
        clock.reset();
        // A fresh session each time: earlier drawings must not leak in.
        final session = ChatSession(engine);
        await for (final chunk in session.create(
          [LlamaTextContent(prompt)],
          params: params,
          enableThinking: thinking,
        )) {
          usage = chunk.usage ?? usage;
          if (chunk.choices.isEmpty) continue;
          final delta = chunk.choices.first.delta;
          final content = delta.content;
          final thinking = delta.thinking;
          if ((content?.isNotEmpty ?? false) ||
              (thinking?.isNotEmpty ?? false)) {
            firstToken ??= clock.elapsed;
          }
          if (content != null) answer += content;
          if (thinking != null) thought += thinking;
          notifyListeners();
        }
      });
    } finally {
      model.release();
    }
    return (
      usage?.promptTokens ?? 0,
      usage?.completionTokens ?? 0,
      usage?.timeToFirstToken ?? firstToken,
    );
  }

  Future<(int, int, Duration?)> _readDeepSeek(
    String prompt,
    String apiKey,
    Stopwatch clock,
  ) async {
    final cancel = _cancel = CancelToken();
    DeepSeekUsage? usage;
    Duration? firstToken;
    try {
      await for (final event in _deepSeek.stream(
        apiKey: apiKey,
        messages: [
          {'role': 'user', 'content': prompt},
        ],
        thinking: thinking,
        cancelToken: cancel,
      )) {
        switch (event) {
          case DeepSeekText(:final text):
            firstToken ??= clock.elapsed;
            answer += text;
          case DeepSeekReasoning(:final text):
            firstToken ??= clock.elapsed;
            thought += text;
          case final DeepSeekUsage u:
            usage = u;
          // No tools are offered here.
          case DeepSeekProgress() ||
              DeepSeekToolCalls() ||
              DeepSeekToolProgress():
            continue;
        }
        notifyListeners();
      }
    } finally {
      if (identical(_cancel, cancel)) _cancel = null;
    }
    return (usage?.promptTokens ?? 0, usage?.completionTokens ?? 0, firstToken);
  }

  void _finish(Stopwatch clock, (int, int, Duration?)? usage) {
    clock.stop();
    answer = answer.trim();
    thought = thought.trim();
    if (answer.isNotEmpty || thought.isNotEmpty) {
      stats = ChatStats(
        promptTokens: usage?.$1 ?? 0,
        completionTokens: usage?.$2 ?? 0,
        firstToken: usage?.$3 ?? clock.elapsed,
        total: clock.elapsed,
      );
    }
    busy = false;
    notifyListeners();
  }

  void stop() {
    if (!busy) return;
    _cancelled = true;
    _cancel?.cancel();
    if (answeredBy == SketchEngine.local) {
      model.cancelDownload();
      model.cancelGeneration();
    }
  }

  @override
  void dispose() {
    stop();
    model.removeListener(notifyListeners);
    super.dispose();
  }
}
