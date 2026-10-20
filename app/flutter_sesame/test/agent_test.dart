import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_sesame/agent/agent_tool.dart';
import 'package:flutter_sesame/agent/paint_tools.dart';
import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_sesame/cloud/deepseek_chat.dart';
import 'package:flutter_sesame/paint/paint_scheme.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers with [lines] and ends, remembering the request body.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.lines);

  final List<String> lines;
  Object? body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    body = options.data;
    return ResponseBody(
      Stream.fromIterable([
        for (final line in lines) Uint8List.fromList(utf8.encode('$line\n')),
      ]),
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

String _delta(Map<String, Object> delta) =>
    'data: ${jsonEncode({
      'choices': [
        {'delta': delta},
      ],
    })}';

/// Replies with the next of [rounds] each time, remembering what was sent.
class _ScriptedDeepSeek extends DeepSeekService {
  _ScriptedDeepSeek(this.rounds) : super(isEnabled: () async => true);

  final List<List<DeepSeekEvent>> rounds;
  final requests = <List<Map<String, Object>>>[];
  final offered = <int>[];

  @override
  Stream<DeepSeekEvent> stream({
    required String apiKey,
    required List<Map<String, Object>> messages,
    List<Map<String, Object>> tools = const [],
    bool thinking = false,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) {
    requests.add([...messages]);
    offered.add(tools.length);
    return Stream.fromIterable(rounds[requests.length - 1]);
  }
}

class _Keys extends DeepSeekKeyStore {
  @override
  Future<String?> read() async => 'sk-test';
}

DeepSeekToolCall _call(String name, Object args, [String id = 'c1']) =>
    DeepSeekToolCall(id: id, name: name, arguments: jsonEncode(args));

void main() {
  test('streamed tool call pieces come back as whole calls', () async {
    final adapter = _Adapter([
      _delta({'content': '好'}),
      _delta({
        'tool_calls': [
          {
            'index': 0,
            'id': 'call_a',
            'type': 'function',
            'function': {'name': 'set_paint_preset', 'arguments': '{"pre'},
          },
        ],
      }),
      _delta({
        'tool_calls': [
          {
            'index': 0,
            'function': {'arguments': 'set": "熊猫"}'},
          },
          {
            'index': 1,
            'id': 'call_b',
            'function': {'name': 'get_paint', 'arguments': '{}'},
          },
        ],
      }),
      'data: [DONE]',
    ]);
    final service = DeepSeekService(
      dio: Dio()..httpClientAdapter = adapter,
      isEnabled: () async => true,
    );
    final tools = [for (final tool in paintTools()) tool.toJson()];
    final events = await service
        .stream(
          apiKey: 'k',
          messages: const [
            {'role': 'user', 'content': '换成熊猫'},
          ],
          tools: tools,
        )
        .toList();
    expect((adapter.body as Map)['tools'], tools);
    expect(events.whereType<DeepSeekText>().single.text, '好');
    final calls = events.whereType<DeepSeekToolCalls>().single.calls;
    expect([for (final c in calls) c.id], ['call_a', 'call_b']);
    expect(calls.first.name, 'set_paint_preset');
    expect(jsonDecode(calls.first.arguments), {'preset': '熊猫'});
    expect(calls.last.name, 'get_paint');
  });

  test('without tools the request carries none', () async {
    final adapter = _Adapter(['data: [DONE]']);
    await DeepSeekService(
      dio: Dio()..httpClientAdapter = adapter,
      isEnabled: () async => true,
    ).stream(apiKey: 'k', messages: const []).drain<void>();
    expect((adapter.body as Map).containsKey('tools'), isFalse);
  });

  group('paint tools', () {
    setUp(() => PaintStore.shared.save(PaintScheme.original));

    test('a preset recolors and keeps the stickers', () async {
      final result = await runAgentTool(
        paintTools(),
        'set_paint_preset',
        '{"preset":"赛博"}',
      );
      expect(result.ok, isTrue);
      expect(result.label, '涂装 → 赛博');
      final cyber = paintPresets.firstWhere((p) => p.$1 == '赛博').$2;
      expect(PaintStore.shared.value.sameColors(cyber), isTrue);
    });

    test('parts take a color and keep their finish', () async {
      final result = await runAgentTool(
        paintTools(),
        'paint_parts',
        jsonEncode({
          'changes': [
            {'part': 'top', 'color': '#ff0000'},
            {'part': 'servo', 'finish': 'glow'},
          ],
        }),
      );
      expect(result.ok, isTrue);
      expect(result.label, '改色：顶盖、舵机');
      final scheme = PaintStore.shared.value;
      expect(colorToHex(scheme[PaintPart.top].color), '#ff0000');
      expect(scheme[PaintPart.top].finish, PaintFinish.matte);
      expect(scheme[PaintPart.servo].finish, PaintFinish.glow);
      expect(
        scheme[PaintPart.servo].color,
        PaintScheme.original[PaintPart.servo].color,
      );
    });

    test('bad input fails without changing the paint', () async {
      for (final (name, args) in [
        ('set_paint_preset', '{"preset":"彩虹"}'),
        ('paint_parts', '{"changes":[{"part":"top","color":"red"}]}'),
        ('paint_parts', '{"changes":[{"part":"head"}]}'),
        ('paint_parts', 'not json'),
        ('fly', '{}'),
      ]) {
        final result = await runAgentTool(paintTools(), name, args);
        expect(result.ok, isFalse, reason: '$name $args');
        expect(jsonDecode(result.toModelJson())['ok'], isFalse);
      }
      expect(PaintStore.shared.value, PaintScheme.original);
    });

    test('get_paint reports the matching preset', () async {
      final result = await runAgentTool(paintTools(), 'get_paint', '');
      expect(result.data['preset'], '原厂');
    });
  });

  test('the chat runs the called tool and answers after it', () async {
    await PaintStore.shared.save(PaintScheme.original);
    final service = _ScriptedDeepSeek([
      [
        DeepSeekToolCalls([
          _call('set_paint_preset', {'preset': '熊猫'}),
        ]),
        const DeepSeekUsage(promptTokens: 100, completionTokens: 10),
      ],
      [
        const DeepSeekText('换好啦，我现在是熊猫！'),
        const DeepSeekUsage(promptTokens: 120, completionTokens: 8),
      ],
    ]);
    final chat = DeepSeekChat(
      tools: paintTools(),
      keys: _Keys(),
      service: service,
    );
    await chat.load();
    await chat.send('换成熊猫');

    final panda = paintPresets.firstWhere((p) => p.$1 == '熊猫').$2;
    expect(PaintStore.shared.value.sameColors(panda), isTrue);
    final reply = chat.messages.last;
    expect(reply.content, '换好啦，我现在是熊猫！');
    expect([for (final a in reply.actions) a.label], ['涂装 → 熊猫']);
    expect(reply.actions.single.ok, isTrue);
    expect(reply.stats?.promptTokens, 220);

    // The second request carries the call and its result.
    final second = service.requests[1];
    expect(second[second.length - 2]['role'], 'assistant');
    expect(second[second.length - 2]['tool_calls'], [
      _call('set_paint_preset', {'preset': '熊猫'}).toJson(),
    ]);
    expect(second.last['role'], 'tool');
    expect(second.last['tool_call_id'], 'c1');
    expect(jsonDecode(second.last['content']! as String)['ok'], isTrue);
    expect(service.offered, [3, 3]);
  });

  test('a model that keeps calling tools is made to answer', () async {
    final looping = [
      DeepSeekToolCalls([_call('get_paint', {})]),
    ];
    final service = _ScriptedDeepSeek([
      for (var i = 0; i < 4; i++) looping,
      [const DeepSeekText('好了')],
    ]);
    final chat = DeepSeekChat(
      tools: paintTools(),
      keys: _Keys(),
      service: service,
    );
    await chat.load();
    await chat.send('看看涂装');
    expect(service.requests, hasLength(5));
    expect(service.offered.last, 0);
    expect(chat.messages.last.actions, hasLength(4));
    expect(chat.messages.last.content, '好了');
  });
}
