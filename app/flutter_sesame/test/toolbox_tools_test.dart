import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_sesame/agent/agent_tool.dart';
import 'package:flutter_sesame/agent/toolbox_tools.dart';
import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_sesame/cloud/deepseek_chat.dart';
import 'package:flutter_sesame/toolbox/mini_app.dart';
import 'package:flutter_sesame/toolbox/mini_app_writer.dart';
import 'package:flutter_test/flutter_test.dart';

const _page = '<!doctype html><html><body><h1>晴 20°</h1></body></html>';

/// Replies with the next of [rounds] each time.
class _ScriptedDeepSeek extends DeepSeekService {
  _ScriptedDeepSeek(this.rounds) : super(isEnabled: () async => true);

  final List<List<DeepSeekEvent>> rounds;
  final maxTokens = <int?>[];
  final requests = <List<Map<String, Object>>>[];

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
    requests.add(messages);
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
  late _ScriptedDeepSeek writerService;

  Future<AgentToolResult> run(String name, Map<String, Object?> args) =>
      runAgentTool(tools, name, jsonEncode(args));

  setUp(() async {
    store = MiniAppStore();
    // The test database is shared, so start empty.
    await store.replaceAll(const []);
    opened = [];
    writerService = _ScriptedDeepSeek([]);
    tools = toolboxTools(
      open: opened.add,
      store: store,
      writer: MiniAppWriter(keys: _Keys(), service: writerService),
    );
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

  test('writes the page with a request of its own', () async {
    writerService.rounds.addAll([
      [
        const DeepSeekText('好的：\n```html\n<!DOCTYPE html><html><body>'),
        const DeepSeekText('<p>2048</p></body></html>\n```'),
      ],
      [const DeepSeekText('<!doctype html><html><body>4096</body></html>')],
    ]);
    final made = await run('create_mini_app', {
      'name': '2048',
      'icon': '🎮',
      'request': '经典 2048，滑动合并',
    });
    expect(made.ok, isTrue);
    expect(
      store.apps.single.html,
      '<!DOCTYPE html><html><body><p>2048</p></body></html>',
    );
    expect(writerService.maxTokens.single, MiniAppWriter.maxTokens);
    expect(
      writerService.requests.single.last['content'],
      contains('经典 2048，滑动合并'),
    );
    expect(opened.single.name, '2048');

    // Changing it sends the current page along.
    final id = store.apps.single.id;
    final changed = await run('update_mini_app', {
      'id': id,
      'request': '目标改成 4096',
    });
    expect(changed.ok, isTrue);
    expect(store.apps.single.html, contains('4096'));
    expect(
      writerService.requests.last.last['content'],
      contains('<p>2048</p>'),
    );
  });

  test('a page cut off in the middle is not kept', () async {
    writerService.rounds.add([
      DeepSeekText('<!doctype html><html><body>${'x' * 2000}'),
    ]);
    final result = await run('create_mini_app', {
      'name': '计算器',
      'icon': '🧮',
      'request': '计算器',
    });
    expect(result.ok, isFalse);
    expect(result.error, contains('截断'));
    expect(store.apps, isEmpty);
    expect(opened, isEmpty);
  });

  test('the chat shows how far the page has got', () async {
    writerService.rounds.add([
      const DeepSeekText('<!doctype html><html><body>'),
      const DeepSeekText('<p>0</p></body></html>'),
    ]);
    final service = _ScriptedDeepSeek([
      [
        const DeepSeekToolCalls([
          DeepSeekToolCall(
            id: 'c1',
            name: 'create_mini_app',
            arguments: '{"name":"计算器","icon":"🧮","request":"计算器"}',
          ),
        ]),
      ],
      [const DeepSeekText('做好啦！')],
    ]);
    final chat = DeepSeekChat(tools: tools, keys: _Keys(), service: service);
    await chat.load();
    final waits = <String>[];
    final asked = <String>[];
    chat.addListener(() {
      final reply = chat.messages.lastOrNull;
      if (reply?.waiting case final waiting?) waits.add(waiting);
      if (reply?.confirm case final confirm?) {
        asked.add(confirm.title);
        confirm.respond(true);
      }
    });
    await chat.send('做一个计算器');
    expect(asked, ['创建应用「🧮 计算器」？']);
    expect(waits, contains('编写应用… 27 字'));
    final reply = chat.messages.last;
    expect(reply.actions.single.label, '做好「计算器」');
    expect(reply.content, '做好啦！');
    expect(reply.waiting, isNull);
    expect(opened.single.name, '计算器');
  });

  test('the chat asks before writing an app', () async {
    final service = _ScriptedDeepSeek([
      [
        const DeepSeekToolCalls([
          DeepSeekToolCall(
            id: 'c1',
            name: 'create_mini_app',
            arguments: '{"name":"计算器","icon":"🧮","request":"计算器"}',
          ),
        ]),
      ],
      [const DeepSeekText('好，那先不做。')],
    ]);
    final chat = DeepSeekChat(tools: tools, keys: _Keys(), service: service);
    await chat.load();
    chat.addListener(() => chat.messages.lastOrNull?.confirm?.respond(false));
    await chat.send('做一个计算器');
    final reply = chat.messages.last;
    expect(reply.actions.single.label, '未创建「计算器」');
    expect(reply.actions.single.ok, isFalse);
    expect(reply.confirm, isNull);
    expect(reply.content, '好，那先不做。');
    expect(writerService.requests, isEmpty);
    expect(opened, isEmpty);
  });
}
