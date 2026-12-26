import 'package:flutter/foundation.dart';

import '../chat/chat_view.dart';
import 'local_model.dart';

export 'local_model.dart' show LlmStats, modelDisplayName, modelSizeBytes;

enum LlmStatus { idle, downloading, loading, ready, generating, failed }

/// Stub kept for compatibility after removing the on-device LLM runtime.
class LocalChat extends ChangeNotifier {
  LocalChat({LocalModel? model}) : model = model ?? LocalModel.shared {
    this.model.addListener(notifyListeners);
  }

  final LocalModel model;
  bool thinking = false;
  String? error;
  final messages = <ChatMessage>[];

  LlmStatus get status => switch (model.status) {
    ModelStatus.idle => LlmStatus.idle,
    ModelStatus.downloading => LlmStatus.downloading,
    ModelStatus.loading => LlmStatus.loading,
    ModelStatus.ready => LlmStatus.ready,
    ModelStatus.failed => LlmStatus.failed,
  };

  Future<void> load() => model.acquire();

  void setThinking(bool value) {
    thinking = value;
    notifyListeners();
  }

  Future<void> send(String text) async {
    error = '本地模型功能已移除';
    notifyListeners();
  }

  void stop() {}

  void clearConversation() {
    messages.clear();
    notifyListeners();
  }

  void clearError() => error = null;

  @override
  void dispose() {
    model.removeListener(notifyListeners);
    super.dispose();
  }
}
