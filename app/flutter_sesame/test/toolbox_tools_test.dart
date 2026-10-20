import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_sesame/agent/agent_tool.dart';
import 'package:flutter_sesame/agent/toolbox_tools.dart';
import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_sesame/cloud/deepseek_chat.dart';
import 'package:flutter_sesame/toolbox/mini_app.dart';
import 'package:flutter_test/flutter_test.dart';

const _page = '<!doctype html><html><body><h1>晴 20°</h1></body></html>';

/// Replies with the next of [rounds] each time.
class _ScriptedDeepSeek extends DeepSeekService {
  _ScriptedDeepSeek(this.rounds) : super(isEnabled: () async => true);

  final List<List<DeepSeekEvent>> rounds;
  final maxTokens = <int?>[];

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
    this.maxTokens.add(maxTokens);
    return Stream.fromIterable(rounds[this.maxTokens.length - 1]);
  }
}

class _Keys extends DeepSeekKeyStore {
  @override
  Future<String?> read() async => 'sk-test';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MiniAppStore store;
  late List<MiniApp> opened;
  late List<AgentTool> tools;

  Future<AgentToolResult> run(String name, Map<String, Object?> args) =>
      runAgentTool(tools, name, jsonEncode(args));

  setUp(() async {
    store = MiniAppStore();
    // The test database is shared, so start empty.
    await store.replaceAll(const []);
    opened = [];
    tools = toolboxTools(open: opened.add, store: store);
  });

  test('creates an app, keeps it and opens it', () async {
    final made = await run('create_mini_app', {
      'name': '天气',
      'icon': '🌤',
      'html': _page,
    });
    expect(made.ok, isTrue);
    expect(made.label, '做好「天气」');
    expect(store.apps.single.name, '天气');
    expect(store.apps.single.html, _page);
    expect(opened.single.id, store.apps.single.id);

    final listed = await run('list_mini_apps', {});
    expect((listed.data['apps']! as List).single, containsPair('name', '天气'));

    // Kept in the database: a new store loads it back.
    final again = MiniAppStore();
    await again.load();
    expect(again.byId(store.apps.single.id)?.name, '天气');
  });

  test('rejects an app without HTML', () async {
    final result = await run('create_mini_app', {
      'name': '空',
      'icon': '❓',
      'html': '你好',
    });
    expect(result.ok, isFalse);
    expect(store.apps, isEmpty);
    expect(opened, isEmpty);
  });

  test('edits an app in place, or says what it could not find', () async {
    await run('create_mini_app', {
      'name': '天气',
      'icon': '🌤',
      'html': _page,
      'open': false,
    });
    expect(opened, isEmpty);
    final id = store.apps.single.id;

    final read = await run('get_mini_app', {'id': id});
    expect(read.data['html'], _page);

    final missing = await run('update_mini_app', {
      'id': id,
      'edits': [
        {'find': '雨', 'replace': '雪'},
      ],
    });
    expect(missing.ok, isFalse);
    expect(missing.error, contains('找不到'));

    final edited = await run('update_mini_app', {
      'id': id,
      'name': '天气预报',
      'edits': [
        {'find': '晴 20°', 'replace': '多云 18°'},
      ],
    });
    expect(edited.ok, isTrue);
    expect(store.apps.single.name, '天气预报');
    expect(store.apps.single.html, contains('多云 18°'));
    expect(opened.single.name, '天气预报');

    final deleted = await run('delete_mini_app', {'id': id});
    expect(deleted.ok, isTrue);
    expect(store.apps, isEmpty);
    expect((await run('open_mini_app', {'id': id})).ok, isFalse);
  });

  test('the chat shows the app being written and allows long calls', () async {
    final service = _ScriptedDeepSeek([
      [
        const DeepSeekToolProgress('create_mini_app', 120),
        DeepSeekToolCalls([
          DeepSeekToolCall(
            id: 'c1',
            name: 'create_mini_app',
            arguments: jsonEncode({'name': '天气', 'icon': '🌤', 'html': _page}),
          ),
        ]),
      ],
      [const DeepSeekText('做好啦，看看天气吧！')],
    ]);
    final chat = DeepSeekChat(tools: tools, keys: _Keys(), service: service);
    await chat.load();
    final waits = <String>[];
    chat.addListener(() {
      if (chat.messages.lastOrNull?.waiting case final waiting?) {
        waits.add(waiting);
      }
    });
    await chat.send('做一个天气应用');
    expect(waits, contains('编写应用… 120 字'));
    expect(service.maxTokens, everyElement(isNotNull));
    final reply = chat.messages.last;
    expect(reply.actions.single.label, '做好「天气」');
    expect(reply.content, '做好啦，看看天气吧！');
    expect(reply.waiting, isNull);
    expect(opened.single.name, '天气');
  });
}
