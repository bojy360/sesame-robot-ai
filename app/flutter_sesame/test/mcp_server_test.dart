import 'dart:convert';
import 'dart:io';

import 'package:flutter_sesame/agent/agent_tool.dart';
import 'package:flutter_sesame/agent/mcp_server.dart';
import 'package:flutter_sesame/agent/skill_export.dart';
import 'package:flutter_sesame/data/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

final _tools = [
  AgentTool(
    name: 'echo',
    description: '原样返回',
    parameters: const {
      'type': 'object',
      'properties': {
        'text': {'type': 'string'},
      },
      'required': ['text'],
    },
    run: (args) async => args['text'] == 'boom'
        ? const AgentToolResult.failed('回声', '炸了')
        : AgentToolResult.ok('回声', {'text': args['text']}),
  ),
];

class _Tokens extends SkillTokenStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> save(String token) async => value = token;
}

Map<String, Object?> _rpc(String method, [Map<String, Object?>? params]) => {
  'jsonrpc': '2.0',
  'id': 7,
  'method': method,
  'params': ?params,
};

void main() {
  group('handler', () {
    final calls = <String>[];
    final handler = McpHandler(
      () => _tools,
      onCall: (name, result, _) => calls.add('$name:${result.ok}'),
    );

    test('initialize echoes a known version and offers tools', () async {
      final known = await handler.handle(
        _rpc('initialize', {'protocolVersion': '2025-03-26'}),
      );
      final result = known!['result']! as Map;
      expect(known['id'], 7);
      expect(result['protocolVersion'], '2025-03-26');
      expect(result['capabilities'], {
        'tools': {'listChanged': false},
      });
      expect((result['serverInfo']! as Map)['name'], 'sesame-robot');
      final unknown = await handler.handle(
        _rpc('initialize', {'protocolVersion': '1999-01-01'}),
      );
      expect(
        (unknown!['result']! as Map)['protocolVersion'],
        McpProtocol.versions.first,
      );
    });

    test('tools/list uses the agent tools as they are', () async {
      final answer = await handler.handle(_rpc('tools/list'));
      final tools = (answer!['result']! as Map)['tools']! as List;
      expect(tools, [
        {
          'name': 'echo',
          'description': '原样返回',
          'inputSchema': _tools.single.parameters,
        },
      ]);
    });

    test('tools/call runs the tool; its failure is a result', () async {
      calls.clear();
      final ok = await handler.handle(
        _rpc('tools/call', {
          'name': 'echo',
          'arguments': {'text': '你好'},
        }),
      );
      final okResult = ok!['result']! as Map;
      expect(okResult['isError'], isFalse);
      final text = ((okResult['content']! as List).single as Map)['text'];
      expect(jsonDecode(text as String), {'ok': true, 'text': '你好'});

      final failed = await handler.handle(
        _rpc('tools/call', {
          'name': 'echo',
          'arguments': {'text': 'boom'},
        }),
      );
      expect((failed!['result']! as Map)['isError'], isTrue);
      expect(calls, ['echo:true', 'echo:false']);
    });

    test('protocol mistakes are JSON-RPC errors', () async {
      Future<int?> code(Object? message) async {
        final answer = await handler.handle(message);
        return ((answer?['error'] as Map?)?['code']) as int?;
      }

      expect(
        await code(_rpc('tools/call', {'name': 'fly'})),
        McpProtocol.invalidParams,
      );
      expect(await code(_rpc('tools/call')), McpProtocol.invalidParams);
      expect(await code(_rpc('resources/list')), McpProtocol.methodNotFound);
      expect(await code([1]), McpProtocol.invalidRequest);
      expect(
        await code({'jsonrpc': '1.0', 'id': 1, 'method': 'ping'}),
        McpProtocol.invalidRequest,
      );
      expect(await code(_rpc('ping')), isNull);
    });

    test('notifications get no answer', () async {
      expect(
        await handler.handle({
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        }),
        isNull,
      );
    });
  });

  group('server', () {
    late _Tokens tokens;
    late SkillServer server;
    final client = HttpClient();

    setUp(() async {
      tokens = _Tokens();
      server = SkillServer(
        tools: () => _tools,
        tokens: tokens,
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        lanAddress: () async => '127.0.0.1',
      );
      await server.load();
    });

    tearDown(() async {
      await server.setEnabled(false);
      server.dispose();
    });

    Future<(int, Object?)> post(
      Object? body, {
      String? token,
      String method = 'POST',
      Map<String, String> headers = const {},
      String path = McpProtocol.path,
    }) async {
      final request = await client.open(
        method,
        '127.0.0.1',
        server.boundPort!,
        path,
      );
      request.headers.set('Authorization', 'Bearer ${token ?? server.token}');
      headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(body is String ? body : jsonEncode(body));
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
    }

    test('off by default; a token is made once', () async {
      expect(server.state, SkillServerState.off);
      expect(server.url, isNull);
      expect(tokens.value, hasLength(43));
      expect(server.token, tokens.value);
    });

    test('answers MCP over HTTP with the token', () async {
      await server.setEnabled(true);
      expect(server.state, SkillServerState.running);
      expect(server.url, 'http://127.0.0.1:${server.boundPort}/mcp');
      expect(await AppDatabase.shared.setting('skill_server_enabled'), '1');

      final (status, body) = await post(
        _rpc('tools/call', {
          'name': 'echo',
          'arguments': {'text': 'hi'},
        }),
      );
      expect(status, 200);
      expect(((body! as Map)['result']! as Map)['isError'], isFalse);

      final runs = await AppDatabase.shared.runs(limit: 1);
      expect(runs.single.kind, 'skill_call');
      expect(runs.single.trigger, '外部调用 echo');

      expect((await post({'jsonrpc': '2.0', 'method': 'x'})).$1, 202);
    });

    test('refuses what it should not serve', () async {
      await server.setEnabled(true);
      final ping = _rpc('ping');
      expect((await post(ping, token: 'wrong')).$1, 401);
      expect((await post(ping, token: '')).$1, 401);
      expect(
        (await post(ping, headers: {'Origin': 'http://evil.example'})).$1,
        403,
      );
      expect((await post(null, method: 'GET')).$1, 405);
      expect((await post(ping, path: '/other')).$1, 404);
      final (status, body) = await post('{not json');
      expect(status, 400);
      expect(((body! as Map)['error']! as Map)['code'], McpProtocol.parseError);
    });

    test('a reset token locks out the old one', () async {
      await server.setEnabled(true);
      final old = server.token;
      await server.resetToken();
      expect(server.token, isNot(old));
      expect((await post(_rpc('ping'), token: old)).$1, 401);
      expect((await post(_rpc('ping'))).$1, 200);
    });

    test('pauses in the background and comes back', () async {
      await server.setEnabled(true);
      await server.setForeground(false);
      expect(server.state, SkillServerState.paused);
      expect(server.boundPort, isNull);
      await server.setForeground(true);
      expect(server.state, SkillServerState.running);
      expect((await post(_rpc('ping'))).$1, 200);
    });
  });

  test('the copied text installs the skill and the MCP server', () {
    const url = 'http://192.168.1.23:8765/mcp';
    const token = 'tok123';
    final skill = skillMarkdown(url: url, token: token);
    expect(skill, startsWith('---\nname: sesame-robot\ndescription: '));
    expect(skill, contains(url));
    expect(codexConfig(url: url, token: token), '''
[mcp_servers.sesame-robot]
url = "$url"
http_headers = { "Authorization" = "Bearer $token" }
''');
    final prompt = codexInstallPrompt(url: url, token: token);
    expect(prompt, contains('~/.agents/skills/sesame-robot/SKILL.md'));
    expect(prompt, contains('~/.codex/config.toml'));
    expect(prompt, contains(skill.trimRight()));
  });
}
