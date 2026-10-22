import 'dart:convert';

import 'package:flutter/foundation.dart';

/// What a tool did: [label] is shown in the chat (「涂装 → 熊猫」), [data]
/// goes back to the model.
class AgentToolResult {
  const AgentToolResult.ok(
    this.label, [
    this.data = const {},
    this.endsChat = false,
  ]) : ok = true,
       error = null;
  const AgentToolResult.failed(this.label, String this.error)
    : ok = false,
      data = const {},
      endsChat = false;

  final bool ok;

  /// The chat cannot go on after this (DeepSeek was switched off), so the
  /// reply ends without asking the model again.
  final bool endsChat;
  final String label;
  final Map<String, Object?> data;
  final String? error;

  /// The `tool` message content.
  String toModelJson() =>
      jsonEncode(ok ? {'ok': true, ...data} : {'ok': false, 'error': error});
}

/// Something the chat agent can do in the app, offered to DeepSeek as a
/// function (OpenAI `tools` format; [parameters] is a JSON Schema).
class AgentTool {
  const AgentTool({
    required this.name,
    required this.description,
    required this.run,
    this.parameters = const {'type': 'object', 'properties': {}},
    this.busyLabel,
    this.progress,
    this.confirm,
  });

  final String name;
  final String description;

  /// Shown while the model is still writing a long call (「编写应用」).
  final String? busyLabel;

  /// While it runs, what it is doing (「编写应用… 1200 字」), for the chat.
  final ValueListenable<String?>? progress;

  /// For costly calls: what to ask the owner before running it with these
  /// args (the in-app chat shows a card); null runs it right away.
  final AgentConfirm Function(Map<String, Object?> args)? confirm;
  final Map<String, Object> parameters;
  final Future<AgentToolResult> Function(Map<String, Object?> args) run;

  Map<String, Object> toJson() => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': parameters,
    },
  };
}

/// What a [AgentTool.confirm] card asks, e.g. 「创建应用？」 with the app's
/// name and request; [label] is the chat's chip when the owner says no.
class AgentConfirm {
  const AgentConfirm({
    required this.title,
    required this.detail,
    required this.yes,
    required this.label,
  });

  final String title;
  final String detail;

  /// The accept button, e.g. 「创建」.
  final String yes;
  final String label;
}

/// Runs the call [name] with the JSON [arguments] the model sent; bad
/// names, bad JSON and thrown errors become failed results. With [approve]
/// (the in-app chat), tools that ask first run only once it says yes.
Future<AgentToolResult> runAgentTool(
  List<AgentTool> tools,
  String name,
  String arguments, {
  Future<bool> Function(AgentConfirm ask)? approve,
}) async {
  final tool = tools.where((t) => t.name == name).firstOrNull;
  if (tool == null) return AgentToolResult.failed(name, '没有这个工具');
  Map<String, Object?> args;
  try {
    final decoded = arguments.trim().isEmpty ? const {} : jsonDecode(arguments);
    if (decoded is! Map) throw const FormatException();
    args = Map<String, Object?>.from(decoded);
  } catch (_) {
    return AgentToolResult.failed(name, '参数不是 JSON 对象');
  }
  if (tool.confirm case final confirm? when approve != null) {
    final ask = confirm(args);
    if (!await approve(ask)) {
      return AgentToolResult.failed(ask.label, '主人没同意，不要再调用，问问主人想怎么改');
    }
  }
  try {
    return await tool.run(args);
  } catch (e) {
    return AgentToolResult.failed(name, '$e');
  }
}
