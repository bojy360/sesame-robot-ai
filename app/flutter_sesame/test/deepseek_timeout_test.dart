import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers every request at once with [lines], one chunk each, then keeps
/// the body open (as DeepSeek does while busy) unless [ends].
class _Adapter implements HttpClientAdapter {
  _Adapter(this.lines, {this.ends = false, this.gap = Duration.zero});

  final List<String> lines;
  final bool ends;
  final Duration gap;
  bool cancelled = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = StreamController<Uint8List>();
    cancelFuture?.then((_) {
      cancelled = true;
      body.close();
    });
    () async {
      for (final line in lines) {
        await Future<void>.delayed(gap);
        if (body.isClosed) return;
        body.add(Uint8List.fromList(utf8.encode('$line\n')));
      }
      if (ends && !body.isClosed) await body.close();
    }();
    return ResponseBody(body.stream, 200);
  }

  @override
  void close({bool force = false}) {}
}

String _data(String content) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': content},
        },
      ],
    })}';

DeepSeekService _service(_Adapter adapter) => DeepSeekService(
  dio: Dio()..httpClientAdapter = adapter,
  isEnabled: () async => true,
  idleTimeout: const Duration(milliseconds: 200),
  completeTimeout: const Duration(milliseconds: 200),
);

const _messages = [
  {'role': 'user', 'content': 'hi'},
];

Future<String> _failure(Future<void> future) async {
  try {
    await future;
  } catch (error) {
    return DeepSeekService.describeError(error);
  }
  fail('did not fail');
}

/// Lets the request's cancel future reach the adapter.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  test('a stream held with keep-alives fails as busy and hangs up', () async {
    final adapter = _Adapter([
      for (var i = 0; i < 20; i++) ': keep-alive',
    ], gap: const Duration(milliseconds: 50));
    final message = await _failure(
      _service(adapter).stream(apiKey: 'k', messages: _messages).toList(),
    );
    expect(message, contains('正忙'));
    await _settle();
    expect(adapter.cancelled, isTrue);
  });

  test('a silent stream fails as unresponsive', () async {
    final message = await _failure(
      _service(_Adapter([])).stream(apiKey: 'k', messages: _messages).toList(),
    );
    expect(message, contains('没有响应'));
  });

  test('a stream that stops mid-reply fails as interrupted', () async {
    final events = <DeepSeekEvent>[];
    final message = await _failure(
      _service(
        _Adapter([_data('你好')]),
      ).stream(apiKey: 'k', messages: _messages).forEach(events.add),
    );
    expect(message, contains('中断'));
    expect(events.whereType<DeepSeekText>().single.text, '你好');
  });

  test('a stream that streams steadily is not cut off', () async {
    final events = await _service(
      _Adapter(
        [for (var i = 0; i < 6; i++) _data('$i'), 'data: [DONE]'],
        ends: true,
        gap: const Duration(milliseconds: 100),
      ),
    ).stream(apiKey: 'k', messages: _messages).toList();
    expect(
      events.whereType<DeepSeekText>().map((e) => e.text).join(),
      '012345',
    );
  });

  test('a held plain completion fails as busy', () async {
    final adapter = _Adapter([
      '',
      '',
      '',
    ], gap: const Duration(milliseconds: 50));
    final message = await _failure(
      _service(adapter).complete(apiKey: 'k', messages: _messages),
    );
    expect(message, contains('没有回复'));
    await _settle();
    expect(adapter.cancelled, isTrue);
  });

  test('cancelling the caller token stops the stream', () async {
    final adapter = _Adapter([
      for (var i = 0; i < 20; i++) ': keep-alive',
    ], gap: const Duration(milliseconds: 20));
    final token = CancelToken();
    final service = DeepSeekService(
      dio: Dio()..httpClientAdapter = adapter,
      isEnabled: () async => true,
    );
    final message = _failure(
      service
          .stream(apiKey: 'k', messages: _messages, cancelToken: token)
          .toList(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    token.cancel();
    expect(await message, '已停止');
    await _settle();
    expect(adapter.cancelled, isTrue);
  });

  test('reports being connected, then queued, before the reply', () async {
    final events = await _service(
      _Adapter([
        ': keep-alive',
        ': keep-alive',
        _data('好'),
        'data: [DONE]',
      ], ends: true),
    ).stream(apiKey: 'k', messages: _messages).toList();
    expect(
      [
        for (final e in events)
          switch (e) {
            DeepSeekProgress(:final stage) => stage.name,
            DeepSeekText(:final text) => text,
            _ => '?',
          },
      ],
      ['connected', 'queued', '好'],
    );
  });
}
