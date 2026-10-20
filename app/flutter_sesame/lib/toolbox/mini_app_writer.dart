import 'package:flutter/foundation.dart';

import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';

const _rules =
    '你是资深前端工程师，为手机 App 里的「工具箱」写 H5 小应用。\n'
    '只输出一个完整的单文件 HTML，从 <!doctype html> 开始到 </html> 结束，'
    '前后不要任何解释，不要 Markdown 代码块。\n'
    '要求：\n'
    '- 含 <meta name="viewport" content="width=device-width,initial-scale=1,'
    'maximum-scale=1,user-scalable=no">；CSS 和 JS 全部内联，'
    '不引用任何外部脚本、样式、字体或图片（图标用 emoji 或 CSS/SVG 画）。\n'
    '- 在手机竖屏 WebView 里全屏使用：布局适配 320–480px 宽，按钮至少 44px 高，'
    '界面简洁好看、配色协调，文字用中文；页面本身已有标题栏，不要再做返回或关闭按钮。\n'
    '- 功能完整可用，不要留 TODO 或示例占位；游戏要支持触摸滑动/点击操作，'
    '需要时用 touch-action: none 防止页面跟着滚动。\n'
    '- 可用 localStorage 保存数据（如最高分、记录）。\n'
    '- 可以用 fetch 访问允许跨域、无需密钥的公开 API，并处理失败；天气用 Open-Meteo：'
    '先 https://geocoding-api.open-meteo.com/v1/search?name=城市&count=1&language=zh 查经纬度，'
    '再 https://api.open-meteo.com/v1/forecast?latitude=..&longitude=..'
    '&current=temperature_2m,weather_code&daily=weather_code,temperature_2m_max,'
    'temperature_2m_min&timezone=auto 查天气。没有定位权限，城市让用户输入并记住。\n'
    '- 不要用 alert、confirm、prompt，提示直接显示在页面上。\n'
    '- 代码精简，总长度尽量不超过 15000 字符。';

/// Writes a 工具箱 app's HTML with a DeepSeek request of its own, so the
/// chat's tool call only carries a short description (a whole page inside
/// a tool call's JSON is easily cut off or skipped by the model).
class MiniAppWriter {
  MiniAppWriter({DeepSeekKeyStore? keys, DeepSeekService? service})
    : _keys = keys ?? DeepSeekKeyStore(),
      _service = service ?? DeepSeekService();

  final DeepSeekKeyStore _keys;
  final DeepSeekService _service;

  /// While writing: 「编写应用… 1200 字」.
  final progress = ValueNotifier<String?>(null);

  static const maxTokens = 8192;

  /// A new page for [request], or [current] changed as [request] says.
  /// Throws a message for the chat when it fails.
  Future<String> write({
    required String request,
    String? name,
    String? current,
  }) async {
    final apiKey = await _keys.read();
    if (apiKey == null) throw '没有设置 DeepSeek API Key';
    final label = current == null ? '编写应用' : '修改应用';
    final clock = Stopwatch()..start();
    final page = StringBuffer();
    var promptTokens = 0, completionTokens = 0;
    var status = 'failed';
    progress.value = '$label…';
    try {
      await for (final event in _service.stream(
        apiKey: apiKey,
        temperature: 0.3,
        maxTokens: maxTokens,
        messages: [
          {'role': 'system', 'content': _rules},
          {
            'role': 'user',
            'content': current == null
                ? '做一个小应用${name == null ? '' : '「$name」'}：$request'
                : '这是现有的小应用${name == null ? '' : '「$name」'}：\n$current\n\n'
                      '按下面的要求修改，输出修改后的完整 HTML：$request',
          },
        ],
      )) {
        switch (event) {
          case DeepSeekText(:final text):
            page.write(text);
            progress.value = '$label… ${page.length} 字';
          case DeepSeekUsage():
            promptTokens += event.promptTokens;
            completionTokens += event.completionTokens;
          default:
        }
      }
      final html = extractHtml(page.toString());
      if (html == null) {
        throw page.length > 1000 ? '代码太长被截断了，换个简单点的要求' : '没有生成出页面';
      }
      status = 'ok';
      return html;
    } catch (e) {
      if (e is String) rethrow;
      throw DeepSeekService.describeError(e);
    } finally {
      progress.value = null;
      await DeepSeekBudget.shared.record(
        kind: 'deep_app',
        status: status,
        trigger: '$label：$request',
        result: '${page.length} 字',
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        durationMs: clock.elapsedMilliseconds,
      );
    }
  }
}

/// The page in a reply: from `<!doctype` (or `<html`) to `</html>`, with
/// any Markdown fence around it dropped; null when there is none or it was
/// cut off.
String? extractHtml(String reply) {
  final lower = reply.toLowerCase();
  var start = lower.indexOf('<!doctype');
  if (start < 0) start = lower.indexOf('<html');
  final end = lower.lastIndexOf('</html>');
  if (start < 0 || end < start) return null;
  return reply.substring(start, end + '</html>'.length);
}
