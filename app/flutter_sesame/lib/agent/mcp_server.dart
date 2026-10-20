import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/app_database.dart';
import 'agent_tool.dart';

/// The app's tools as an MCP server (Streamable HTTP, stateless, JSON
/// responses only), so outside AIs such as Codex can drive the app the way
/// the in-app chat does. Protocol and safety notes: `docs/mcp-skill.md`.
abstract final class McpProtocol {
  static const serverName = 'sesame-robot';
  static const serverVersion = '1.0.0';
  static const path = '/mcp';
  static const defaultPort = 8765;

  /// Newest first; the client's version is echoed when it is one of these.
  static const versions = ['2025-06-18', '2025-03-26', '2024-11-05'];

  static const instructions =
      '控制「小蛛机器人」手机 App：涂装、设置开关、摄像头和 VR。'
      '改之前不确定现在的状态就先用 get_paint / get_settings 查看。'
      '打开摄像头或 VR 会把手机切到对应页面。';

  static const parseError = -32700;
  static const invalidRequest = -32600;
  static const methodNotFound = -32601;
  static const invalidParams = -32602;
}

/// Answers MCP JSON-RPC messages with [tools]; no sockets, so it can be
/// tested alone. [onCall] hears every tool call and its result.
class McpHandler {
  McpHandler(this.tools, {this.onCall});

  final List<AgentTool> Function() tools;
  final void Function(String name, AgentToolResult result, Duration took)?
  onCall;

  /// The response to [message], or null for a notification.
  Future<Map<String, Object?>?> handle(Object? message) async {
    if (message is! Map) {
      return _error(null, McpProtocol.invalidRequest, '不是 JSON-RPC 请求');
    }
    final id = message['id'];
    final method = message['method'];
    // Notifications (no id), e.g. notifications/initialized, need no answer.
    if (!message.containsKey('id')) return null;
    if (message['jsonrpc'] != '2.0' || method is! String) {
      return _error(id, McpProtocol.invalidRequest, '不是 JSON-RPC 2.0 请求');
    }
    final params = message['params'];
    switch (method) {
      case 'initialize':
        final asked = params is Map ? params['protocolVersion'] : null;
        return _result(id, {
          'protocolVersion': McpProtocol.versions.contains(asked)
              ? asked
              : McpProtocol.versions.first,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {
            'name': McpProtocol.serverName,
            'title': '小蛛机器人',
            'version': McpProtocol.serverVersion,
          },
          'instructions': McpProtocol.instructions,
        });
      case 'ping':
        return _result(id, {});
      case 'tools/list':
        return _result(id, {
          'tools': [
            for (final tool in tools())
              {
                'name': tool.name,
                'description': tool.description,
                'inputSchema': tool.parameters,
              },
          ],
        });
      case 'tools/call':
        final name = params is Map ? params['name'] : null;
        if (name is! String) {
          return _error(id, McpProtocol.invalidParams, '缺少工具名 name');
        }
        final list = tools();
        if (!list.any((t) => t.name == name)) {
          return _error(id, McpProtocol.invalidParams, '没有工具 $name');
        }
        final args = params is Map ? params['arguments'] : null;
        final clock = Stopwatch()..start();
        final result = await runAgentTool(
          list,
          name,
          args == null ? '' : jsonEncode(args),
        );
        onCall?.call(name, result, clock.elapsed);
        // Tool failures are results the model should read, not errors.
        return _result(id, {
          'content': [
            {'type': 'text', 'text': result.toModelJson()},
          ],
          'isError': !result.ok,
        });
      default:
        return _error(id, McpProtocol.methodNotFound, '不支持 $method');
    }
  }

  static Map<String, Object?> _result(
    Object? id,
    Map<String, Object?> result,
  ) => {'jsonrpc': '2.0', 'id': id, 'result': result};

  static Map<String, Object?> _error(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };
}

/// The bearer token outside clients must send, kept in secure storage.
class SkillTokenStore {
  SkillTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'skill_token';
  final FlutterSecureStorage _storage;

  Future<String?> read() => _storage.read(key: _key);

  Future<void> save(String token) => _storage.write(key: _key, value: token);
}

/// 32 random bytes, URL-safe.
String newSkillToken() {
  final random = Random.secure();
  return base64Url
      .encode([for (var i = 0; i < 32; i++) random.nextInt(256)])
      .replaceAll('=', '');
}

enum SkillServerState { off, starting, running, paused, failed }

/// Runs [McpHandler] on the phone's LAN address while switched on and the
/// app is in the foreground ([setForeground]). Every request needs
/// `Authorization: Bearer <token>`; browser requests (with an `Origin`)
/// are refused, against DNS rebinding.
class SkillServer extends ChangeNotifier {
  SkillServer({
    required List<AgentTool> Function() tools,
    SkillTokenStore? tokens,
    AppDatabase? db,
    this.port = McpProtocol.defaultPort,
    this.bindAddress,
    Future<String?> Function()? lanAddress,
  }) : _tokens = tokens ?? SkillTokenStore(),
       _db = db ?? AppDatabase.shared,
       _lanAddress = lanAddress ?? findLanAddress {
    _handler = McpHandler(tools, onCall: _record);
  }

  static const _enabledKey = 'skill_server_enabled';
  static const maxBodyBytes = 256 * 1024;

  final SkillTokenStore _tokens;
  final AppDatabase _db;
  final Future<String?> Function() _lanAddress;
  late final McpHandler _handler;

  /// The port to listen on; 0 picks a free one (tests).
  final int port;

  /// Where to listen; all interfaces by default.
  final InternetAddress? bindAddress;

  bool enabled = false;
  bool _foreground = true;
  SkillServerState state = SkillServerState.off;
  String? error;
  String? token;

  /// The phone's Wi-Fi address while running, null without one.
  String? address;
  HttpServer? _server;
  Future<void>? _loading;
  Future<void> _work = Future.value();

  /// The port actually listened on.
  int? get boundPort => _server?.port;

  /// What clients connect to, while running on a known address.
  String? get url => address == null || boundPort == null
      ? null
      : 'http://$address:$boundPort${McpProtocol.path}';

  Future<void> load() => _loading ??= () async {
    enabled = await _db.setting(_enabledKey) == '1';
    try {
      token = await _tokens.read();
      if (token == null || token!.isEmpty) {
        token = newSkillToken();
        await _tokens.save(token!);
      }
    } catch (e) {
      error = '读取令牌失败：$e';
    }
    await _sync();
  }();

  Future<void> setEnabled(bool value) async {
    await load();
    enabled = value;
    await _db.setSetting(_enabledKey, value ? '1' : '0');
    await _sync();
  }

  /// The server only runs in the foreground: tools change what is on
  /// screen, and the system may stop a backgrounded app anyway.
  Future<void> setForeground(bool value) async {
    if (_foreground == value) return;
    _foreground = value;
    await _sync();
  }

  /// A new token; clients with the old one are refused from now on.
  Future<void> resetToken() async {
    await load();
    final value = newSkillToken();
    await _tokens.save(value);
    token = value;
    notifyListeners();
  }

  /// Starts or stops to match [enabled] and the foreground, one change at
  /// a time.
  Future<void> _sync() => _work = _work.then((_) async {
    final run = enabled && _foreground;
    if (run && _server == null) {
      await _start();
    } else if (!run && _server != null) {
      await _server!.close(force: true);
      _server = null;
    }
    if (!run) {
      state = enabled ? SkillServerState.paused : SkillServerState.off;
      address = null;
    }
    notifyListeners();
  });

  Future<void> _start() async {
    state = SkillServerState.starting;
    error = null;
    notifyListeners();
    try {
      final server = _server = await HttpServer.bind(
        bindAddress ?? InternetAddress.anyIPv4,
        port,
      );
      server.listen(_serve, onError: (Object e) => debugPrint('Skill: $e'));
      address = await _lanAddress();
      state = SkillServerState.running;
    } catch (e) {
      _server = null;
      state = SkillServerState.failed;
      error = e is SocketException ? '端口 $port 被占用或不可用' : '$e';
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    Future<void> reply(int status, [Object? body]) async {
      response.statusCode = status;
      if (body != null) {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(body));
      }
      await response.close();
    }

    try {
      if (request.uri.path != McpProtocol.path) return await reply(404);
      if (request.headers.value('origin') != null) return await reply(403);
      if (!_authorized(request.headers.value('authorization'))) {
        response.headers.set('WWW-Authenticate', 'Bearer');
        return await reply(401);
      }
      // No server-to-client stream and no sessions to end.
      if (request.method != 'POST') {
        response.headers.set('Allow', 'POST');
        return await reply(405);
      }
      final bytes = <int>[];
      await for (final chunk in request) {
        bytes.addAll(chunk);
        if (bytes.length > maxBodyBytes) return await reply(413);
      }
      Object? message;
      try {
        message = jsonDecode(utf8.decode(bytes));
      } catch (_) {
        return await reply(400, {
          'jsonrpc': '2.0',
          'id': null,
          'error': {'code': McpProtocol.parseError, 'message': '不是 JSON'},
        });
      }
      final answer = await _handler.handle(message);
      // A notification is accepted without a body.
      return answer == null ? await reply(202) : await reply(200, answer);
    } catch (e) {
      debugPrint('Skill: $e');
      try {
        await reply(500);
      } catch (_) {}
    }
  }

  bool _authorized(String? header) {
    final expected = token;
    if (expected == null || header == null) return false;
    const prefix = 'Bearer ';
    if (!header.startsWith(prefix)) return false;
    final given = utf8.encode(header.substring(prefix.length).trim());
    final want = utf8.encode(expected);
    if (given.length != want.length) return false;
    // Constant time, so the token cannot be guessed byte by byte.
    var diff = 0;
    for (var i = 0; i < want.length; i++) {
      diff |= given[i] ^ want[i];
    }
    return diff == 0;
  }

  void _record(String name, AgentToolResult result, Duration took) {
    unawaited(
      _db.insertRun(
        BrainRun(
          time: DateTime.now(),
          kind: 'skill_call',
          status: result.ok ? 'ok' : 'failed',
          trigger: '外部调用 $name',
          result: result.ok ? result.label : '${result.label}：${result.error}',
          durationMs: took.inMilliseconds,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _server?.close(force: true);
    _server = null;
    super.dispose();
  }
}

/// The phone's IPv4 address on Wi-Fi (or another private network), for
/// clients on the same network.
Future<String?> findLanAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    bool private(InternetAddress a) {
      final b = a.rawAddress;
      return b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168);
    }

    String? fallback;
    for (final interface in interfaces) {
      final wifi = RegExp(r'^(wlan|en|wl)').hasMatch(interface.name);
      for (final address in interface.addresses) {
        if (address.isLoopback || !private(address)) continue;
        if (wifi) return address.address;
        fallback ??= address.address;
      }
    }
    return fallback;
  } catch (_) {
    return null;
  }
}
