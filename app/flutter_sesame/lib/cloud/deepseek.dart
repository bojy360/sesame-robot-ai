import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'deepseek_budget.dart';

abstract final class DeepSeekConfig {
  static const baseUrl = 'https://api.deepseek.com';
  static const model = 'deepseek-v4-flash';
  static const displayName = 'DeepSeek V4 Flash';
}

/// The DeepSeek API key, kept only in the device's secure storage
/// (Keychain / Android Keystore), never in project files.
class DeepSeekKeyStore {
  DeepSeekKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _storageKey = 'deepseek_api_key';
  final FlutterSecureStorage _storage;

  Future<String?> read() async {
    final value = await _storage.read(key: _storageKey);
    return value == null || value.trim().isEmpty ? null : value.trim();
  }

  /// Saves [apiKey]; an empty value deletes the stored key.
  Future<void> save(String apiKey) async {
    final value = apiKey.trim();
    if (value.isEmpty) {
      await _storage.delete(key: _storageKey);
    } else {
      await _storage.write(key: _storageKey, value: value);
    }
  }
}

/// One event of a streamed reply.
sealed class DeepSeekEvent {
  const DeepSeekEvent();
}

class DeepSeekText extends DeepSeekEvent {
  const DeepSeekText(this.text);
  final String text;
}

/// Part of the reasoning, sent before the answer when thinking is on.
class DeepSeekReasoning extends DeepSeekEvent {
  const DeepSeekReasoning(this.text);
  final String text;
}

class DeepSeekUsage extends DeepSeekEvent {
  const DeepSeekUsage({
    required this.promptTokens,
    required this.completionTokens,
  });
  final int promptTokens;
  final int completionTokens;
}

/// Thrown instead of sending a request while DeepSeek is switched off.
class DeepSeekDisabledException implements Exception {
  const DeepSeekDisabledException();

  @override
  String toString() => 'DeepSeek 已关闭';
}

/// Streams chat completions from DeepSeek (OpenAI-compatible SSE). Every
/// request first checks the master switch ([DeepSeekBudget.enabled]).
class DeepSeekService {
  DeepSeekService({Dio? dio, Future<bool> Function()? isEnabled})
    : _isEnabled = isEnabled ?? DeepSeekBudget.shared.isEnabled,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: DeepSeekConfig.baseUrl,
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 90),
            ),
          );

  final Dio _dio;
  final Future<bool> Function() _isEnabled;

  Future<void> _checkEnabled() async {
    if (!await _isEnabled()) throw const DeepSeekDisabledException();
  }

  /// [messages] are OpenAI-style `{role, content}` maps.
  Stream<DeepSeekEvent> stream({
    required String apiKey,
    required List<Map<String, Object>> messages,
    bool thinking = false,
    double? temperature,
    CancelToken? cancelToken,
  }) async* {
    await _checkEnabled();
    final response = await _dio.post<ResponseBody>(
      '/chat/completions',
      cancelToken: cancelToken,
      data: {
        'model': DeepSeekConfig.model,
        'messages': messages,
        'stream': true,
        'stream_options': {'include_usage': true},
        // V4 thinks by default; the robot's replies usually should not.
        'thinking': {'type': thinking ? 'enabled' : 'disabled'},
        'temperature': ?temperature,
      },
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          'Authorization': 'Bearer $apiKey',
          'Content-Type': 'application/json',
          'Accept': 'text/event-stream',
        },
      ),
    );
    final body = response.data;
    if (body == null) throw const FormatException('DeepSeek 返回了空响应');
    final lines = body.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      final event = _parse(line);
      if (event == null) continue;
      final (json, delta) = event;
      final usage = json['usage'];
      if (usage is Map) {
        yield DeepSeekUsage(
          promptTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
          completionTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
        );
      }
      final reasoning = delta?['reasoning_content'];
      if (reasoning is String && reasoning.isNotEmpty) {
        yield DeepSeekReasoning(reasoning);
      }
      final content = delta?['content'];
      if (content is String && content.isNotEmpty) yield DeepSeekText(content);
    }
  }

  /// One non-streamed completion; [json] asks for a JSON object reply.
  Future<({String content, int promptTokens, int completionTokens})> complete({
    required String apiKey,
    required List<Map<String, Object>> messages,
    bool json = false,
    double temperature = 0,
  }) async {
    await _checkEnabled();
    final response = await _dio.post<Map<String, dynamic>>(
      '/chat/completions',
      data: {
        'model': DeepSeekConfig.model,
        'messages': messages,
        'stream': false,
        'thinking': {'type': 'disabled'},
        'temperature': temperature,
        if (json) 'response_format': {'type': 'json_object'},
      },
      options: Options(
        receiveTimeout: const Duration(seconds: 120),
        headers: {
          'Authorization': 'Bearer $apiKey',
          'Content-Type': 'application/json',
        },
      ),
    );
    final choices = response.data?['choices'];
    final first = choices is List && choices.isNotEmpty ? choices.first : null;
    final message = first is Map ? first['message'] : null;
    final content = message is Map ? message['content'] : null;
    if (content is! String || content.trim().isEmpty) {
      throw const FormatException('DeepSeek 返回了空内容');
    }
    final usage = response.data?['usage'];
    int tokens(String key) =>
        usage is Map ? (usage[key] as num?)?.toInt() ?? 0 : 0;
    return (
      content: content,
      promptTokens: tokens('prompt_tokens'),
      completionTokens: tokens('completion_tokens'),
    );
  }

  /// Asks about a JPEG image ([question] as the user's text).
  Future<({String content, int promptTokens, int completionTokens})>
  describeImage({
    required String apiKey,
    required String system,
    required String question,
    required List<int> jpeg,
  }) => complete(
    apiKey: apiKey,
    temperature: 0.7,
    messages: [
      {'role': 'system', 'content': system},
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': question},
          {
            'type': 'image_url',
            'image_url': {
              'url': 'data:image/jpeg;base64,${base64Encode(jpeg)}',
              'detail': 'low',
            },
          },
        ],
      },
    ],
  );

  static (Map<String, dynamic>, Map<String, dynamic>?)? _parse(String line) {
    if (!line.startsWith('data:')) return null;
    final data = line.substring(5).trim();
    if (data.isEmpty || data == '[DONE]') return null;
    try {
      final json = jsonDecode(data);
      if (json is! Map<String, dynamic>) return null;
      final choices = json['choices'];
      final first = choices is List && choices.isNotEmpty
          ? choices.first
          : null;
      final delta = first is Map ? first['delta'] : null;
      return (json, delta is Map ? Map<String, dynamic>.from(delta) : null);
    } catch (_) {
      return null;
    }
  }

  /// A readable message for a failed request.
  static String describeError(Object error) {
    if (error is DeepSeekDisabledException) return '$error';
    if (error is! DioException) return '$error';
    return switch (error.response?.statusCode) {
      401 => 'API Key 无效或已失效，请重新设置',
      402 => 'DeepSeek 账户余额不足',
      429 => '请求太频繁，稍后再试',
      final int code when code >= 500 => 'DeepSeek 服务暂时不可用（$code）',
      final int code => 'DeepSeek 请求失败（$code）',
      null => switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout => '连接 DeepSeek 超时',
        DioExceptionType.cancel => '已停止',
        _ => '网络连接失败，请检查网络',
      },
    };
  }
}
