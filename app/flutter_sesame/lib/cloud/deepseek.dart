import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'deepseek_budget.dart';

abstract final class DeepSeekConfig {
  static const baseUrl = 'https://api.deepseek.com';
  // `deepseek-v4-flash` is a retired alias that DeepSeek still serves.
  static const model = 'deepseek-flash';
  static const displayName = 'DeepSeek V4.1 Flash';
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

/// How far a request has got before its first token: DeepSeek answered
/// ([connected]), then may hold it in its queue ([queued]) while busy.
enum DeepSeekStage { connected, queued }

class DeepSeekProgress extends DeepSeekEvent {
  const DeepSeekProgress(this.stage);
  final DeepSeekStage stage;
}

/// A function the model asked to call; [arguments] is its JSON text.
class DeepSeekToolCall {
  const DeepSeekToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;
  final String name;
  final String arguments;

  /// As it goes back in the assistant message.
  Map<String, Object> toJson() => {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': arguments},
  };
}

/// A piece of a tool call has arrived: the call [name] (empty until known)
/// and how many characters of arguments it has so far.
class DeepSeekToolProgress extends DeepSeekEvent {
  const DeepSeekToolProgress(this.name, this.length);
  final String name;
  final int length;
}

/// The calls of one reply, sent once the stream has ended.
class DeepSeekToolCalls extends DeepSeekEvent {
  const DeepSeekToolCalls(this.calls);
  final List<DeepSeekToolCall> calls;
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

/// A request that DeepSeek accepted but did not answer in time.
class DeepSeekTimeoutException implements Exception {
  const DeepSeekTimeoutException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Streams chat completions from DeepSeek (OpenAI-compatible SSE). Every
/// request first checks the master switch ([DeepSeekBudget.enabled]).
///
/// Dio's `receiveTimeout` only covers the response headers, and DeepSeek
/// sends those at once: when busy it then holds the request for up to ten
/// minutes, sending only `: keep-alive` comments (empty lines when not
/// streaming). So the body is timed here: a stream fails after
/// [idleTimeout] without a data line, a plain completion after
/// [completeTimeout] in all.
class DeepSeekService {
  DeepSeekService({
    Dio? dio,
    Future<bool> Function()? isEnabled,
    this.idleTimeout = const Duration(seconds: 90),
    this.completeTimeout = const Duration(seconds: 120),
  }) : _isEnabled = isEnabled ?? DeepSeekBudget.shared.isEnabled,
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
  final Duration idleTimeout;
  final Duration completeTimeout;

  /// A token of our own, so a timeout can abort the request; cancelling
  /// [outer] cancels it too.
  static CancelToken _linked(CancelToken? outer) {
    final token = CancelToken();
    outer?.whenCancel.then((_) {
      if (!token.isCancelled) token.cancel();
    });
    return token;
  }

  Future<void> _checkEnabled() async {
    if (!await _isEnabled()) throw const DeepSeekDisabledException();
  }

  /// [messages] are OpenAI-style `{role, content}` maps; [tools] are
  /// OpenAI-style function definitions, whose calls arrive as one
  /// [DeepSeekToolCalls] at the end.
  Stream<DeepSeekEvent> stream({
    required String apiKey,
    required List<Map<String, Object>> messages,
    List<Map<String, Object>> tools = const [],
    bool thinking = false,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async* {
    await _checkEnabled();
    final cancel = _linked(cancelToken);
    final response = await _dio.post<ResponseBody>(
      '/chat/completions',
      cancelToken: cancel,
      data: {
        'model': DeepSeekConfig.model,
        'messages': messages,
        'stream': true,
        'stream_options': {'include_usage': true},
        // V4 thinks by default; the robot's replies usually should not.
        'thinking': {'type': thinking ? 'enabled' : 'disabled'},
        'temperature': ?temperature,
        'max_tokens': ?maxTokens,
        if (tools.isNotEmpty) 'tools': tools,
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
    yield const DeepSeekProgress(DeepSeekStage.connected);
    var queued = false;
    var answered = false;
    final lines = body.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        // Data lines, plus the first keep-alive comment (to report the
        // queue); later comments do not count as activity.
        .where((line) {
          if (line.startsWith('data:')) return true;
          if (!line.startsWith(':') || answered || queued) return false;
          return queued = true;
        })
        .timeout(
          idleTimeout,
          onTimeout: (sink) {
            final seconds = idleTimeout.inSeconds;
            sink
              ..addError(
                DeepSeekTimeoutException(
                  answered
                      ? 'DeepSeek 回复中断（$seconds 秒没有新内容）'
                      : queued
                      ? 'DeepSeek 正忙，排队 $seconds 秒仍未开始'
                      : 'DeepSeek $seconds 秒没有响应',
                ),
              )
              ..close();
          },
        );
    // Tool calls arrive in pieces, keyed by their index.
    final calls = <int, ({String id, String name, StringBuffer arguments})>{};
    try {
      await for (final line in lines) {
        if (line.startsWith(':')) {
          yield const DeepSeekProgress(DeepSeekStage.queued);
          continue;
        }
        answered = true;
        final event = _parse(line);
        if (event == null) continue;
        final (json, delta) = event;
        final usage = json['usage'];
        if (usage is Map) {
          yield DeepSeekUsage(
            promptTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
            completionTokens:
                (usage['completion_tokens'] as num?)?.toInt() ?? 0,
          );
        }
        final reasoning = delta?['reasoning_content'];
        if (reasoning is String && reasoning.isNotEmpty) {
          yield DeepSeekReasoning(reasoning);
        }
        final content = delta?['content'];
        if (content is String && content.isNotEmpty) {
          yield DeepSeekText(content);
        }
        final toolCalls = delta?['tool_calls'];
        if (toolCalls is List) {
          for (final piece in toolCalls.whereType<Map>()) {
            final index = (piece['index'] as num?)?.toInt() ?? calls.length;
            final function = piece['function'];
            final call = calls[index] ??= (
              id: '',
              name: '',
              arguments: StringBuffer(),
            );
            final id = piece['id'];
            final name = function is Map ? function['name'] : null;
            calls[index] = (
              id: id is String && id.isNotEmpty ? id : call.id,
              name: name is String && name.isNotEmpty ? name : call.name,
              arguments: call.arguments,
            );
            final arguments = function is Map ? function['arguments'] : null;
            if (arguments is String) call.arguments.write(arguments);
            yield DeepSeekToolProgress(
              calls[index]!.name,
              call.arguments.length,
            );
          }
        }
      }
      if (calls.isNotEmpty) {
        final sorted = calls.keys.toList()..sort();
        yield DeepSeekToolCalls([
          for (final index in sorted)
            DeepSeekToolCall(
              id: calls[index]!.id.isEmpty ? 'call_$index' : calls[index]!.id,
              name: calls[index]!.name,
              arguments: calls[index]!.arguments.toString(),
            ),
        ]);
      }
    } finally {
      // Ends the connection however the stream ended (done, failed, timed
      // out or the listener stopped).
      if (!cancel.isCancelled) cancel.cancel();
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
    final cancel = CancelToken();
    final response = await _dio
        .post<Map<String, dynamic>>(
          '/chat/completions',
          cancelToken: cancel,
          data: {
            'model': DeepSeekConfig.model,
            'messages': messages,
            'stream': false,
            'thinking': {'type': 'disabled'},
            'temperature': temperature,
            if (json) 'response_format': {'type': 'json_object'},
          },
          options: Options(
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Content-Type': 'application/json',
            },
          ),
        )
        .timeout(
          completeTimeout,
          onTimeout: () {
            cancel.cancel();
            throw DeepSeekTimeoutException(
              'DeepSeek ${completeTimeout.inSeconds} 秒没有回复，可能正忙',
            );
          },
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
    if (error is DeepSeekTimeoutException) return '$error';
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
