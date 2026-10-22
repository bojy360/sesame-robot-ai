import '../toolbox/mini_app.dart';
import '../toolbox/mini_app_sheet.dart';
import '../toolbox/mini_app_writer.dart';
import 'agent_tool.dart';

/// For callers that write the page themselves (outside AIs over MCP).
const _htmlRules =
    '完整的单文件 HTML，CSS/JS 内联，不引用外部资源，适配手机竖屏 WebView；'
    '可 fetch 允许跨域的公开 API、用 localStorage；不要用 alert/confirm/prompt。';

/// Tools for the 工具箱: make, change, open and delete small H5 apps.
/// [open] shows an app the way a tap in the 工具箱 does. Pages are written
/// by [writer] from a short `request` (a separate DeepSeek request), unless
/// the caller passes the `html` itself.
List<AgentTool> toolboxTools({
  required void Function(MiniApp app) open,
  MiniAppStore? store,
  MiniAppWriter? writer,
}) {
  final apps = store ?? MiniAppStore.shared;
  final pages = writer ?? MiniAppWriter();

  String? checkHtml(Object? html) {
    if (html is! String || !html.contains('<')) return '没有 HTML';
    if (html.length > MiniAppStore.maxHtmlLength) return 'HTML 太长';
    return null;
  }

  String cleanName(Object? name) {
    final text = '${name ?? ''}'.trim();
    return text.length > 12 ? text.substring(0, 12) : text;
  }

  String cleanIcon(Object? icon) {
    final text = '${icon ?? ''}'.trim();
    if (text.isEmpty) return '🧩';
    final runes = text.runes.take(2);
    return String.fromCharCodes(runes);
  }

  Future<MiniApp?> find(Object? id) async {
    await apps.load();
    return apps.byId(id is String ? id : null);
  }

  Map<String, Object?> summary(MiniApp app) => {
    'id': app.id,
    'name': app.name,
    'icon': app.icon,
    'size': app.html.length,
  };

  const idParam = {'type': 'string', 'description': '应用 id（list_mini_apps 查）'};

  return [
    AgentTool(
      name: 'list_mini_apps',
      description: '列出工具箱里的小应用（主人用对话做的 H5 小程序）。',
      run: (_) async {
        await apps.load();
        return AgentToolResult.ok('查看工具箱', {
          'apps': [for (final app in apps.apps) summary(app)],
        });
      },
    ),
    AgentTool(
      name: 'create_mini_app',
      description:
          '做一个新的 H5 小应用放进工具箱（像小程序），做好自动打开给主人看。'
          '主人说做/写/创建一个工具、小游戏或小应用（计算器、2048、天气、记账、倒计时等）时用。'
          '只需在 request 里写清需求（功能、玩法、界面风格），App 会另外生成代码，'
          '要一两分钟；不要在对话里写代码。',
      busyLabel: '编写应用',
      progress: pages.progress,
      // Writing the page is a second, long DeepSeek request.
      confirm: (args) {
        final name = cleanName(args['name']);
        return AgentConfirm(
          title: '创建应用「${cleanIcon(args['icon'])} $name」？',
          detail: '${args['request'] ?? ''}'.trim(),
          yes: '创建',
          label: '未创建「$name」',
        );
      },
      parameters: {
        'type': 'object',
        'properties': {
          'name': {'type': 'string', 'description': '应用名，2–6 个字'},
          'icon': {'type': 'string', 'description': '一个 emoji 作图标'},
          'request': {'type': 'string', 'description': '详细需求：要有哪些功能、怎么操作、界面风格'},
          'html': {
            'type': 'string',
            'description': '只有你自己已写好完整页面时才给，此时不再生成。要求：$_htmlRules',
          },
          'open': {'type': 'boolean', 'description': '做好后打开，默认 true'},
        },
        'required': ['name', 'icon'],
      },
      run: (args) async {
        final name = cleanName(args['name']);
        if (name.isEmpty) return const AgentToolResult.failed('做应用', '没有名字');
        await apps.load();
        if (apps.apps.length >= MiniAppStore.maxApps) {
          return const AgentToolResult.failed('做应用', '工具箱满了，先删掉一些');
        }
        final request = '${args['request'] ?? ''}'.trim();
        String html;
        if (args['html'] != null) {
          if (checkHtml(args['html']) case final reason?) {
            return AgentToolResult.failed('做应用', reason);
          }
          html = args['html']! as String;
        } else {
          try {
            html = await pages.write(
              request: request.isEmpty ? name : request,
              name: name,
            );
          } catch (e) {
            return AgentToolResult.failed('做「$name」', '$e');
          }
        }
        final app = await apps.create(
          name: name,
          icon: cleanIcon(args['icon']),
          html: html,
        );
        if (app == null) {
          return const AgentToolResult.failed('做应用', '工具箱满了，先删掉一些');
        }
        final opened = args['open'] != false;
        if (opened) open(app);
        return AgentToolResult.ok('做好「${app.name}」', {
          ...summary(app),
          'opened': opened,
        });
      },
    ),
    AgentTool(
      name: 'get_mini_app',
      description:
          '读取一个小应用的 HTML 和它最近一次打开时的 JS 报错。'
          '一般不需要：用 update_mini_app 的 request 修改时报错会自动带上。',
      parameters: {
        'type': 'object',
        'properties': {'id': idParam},
        'required': ['id'],
      },
      run: (args) async {
        final app = await find(args['id']);
        if (app == null) return const AgentToolResult.failed('读取应用', '没有这个应用');
        return AgentToolResult.ok('读取「${app.name}」', {
          ...summary(app),
          'html': app.html,
          'errors': miniAppErrors[app.id] ?? const [],
        });
      },
    ),
    AgentTool(
      name: 'update_mini_app',
      description:
          '修改工具箱里的小应用（改功能、修 bug、换样式、改名、换图标），改完默认重新打开。'
          '一般只需在 request 里写清要怎么改，App 会另外改写代码（会带上最近的 JS 报错）。'
          '自己已有代码时也可以用 edits（逐条把 find 原文替换成 replace，find 要唯一）'
          '或完整的新 html。只改名或图标时不用给 request。',
      busyLabel: '修改应用',
      progress: pages.progress,
      parameters: {
        'type': 'object',
        'properties': {
          'id': idParam,
          'name': {'type': 'string'},
          'icon': {'type': 'string'},
          'request': {'type': 'string', 'description': '要怎么改'},
          'html': {'type': 'string', 'description': '完整的新 HTML'},
          'edits': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'find': {'type': 'string'},
                'replace': {'type': 'string'},
              },
              'required': ['find', 'replace'],
            },
          },
          'open': {'type': 'boolean', 'description': '改好后打开，默认 true'},
        },
        'required': ['id'],
      },
      run: (args) async {
        final app = await find(args['id']);
        if (app == null) return const AgentToolResult.failed('改应用', '没有这个应用');
        var html = app.html;
        final request = '${args['request'] ?? ''}'.trim();
        if (request.isNotEmpty &&
            args['html'] == null &&
            args['edits'] == null) {
          final errors = miniAppErrors[app.id] ?? const <String>[];
          try {
            html = await pages.write(
              request: [
                request,
                if (errors.isNotEmpty) '最近打开时的 JS 报错：\n${errors.join('\n')}',
              ].join('\n'),
              name: app.name,
              current: app.html,
            );
          } catch (e) {
            return AgentToolResult.failed('改「${app.name}」', '$e');
          }
        }
        if (args['html'] != null) {
          if (checkHtml(args['html']) case final reason?) {
            return AgentToolResult.failed('改应用', reason);
          }
          html = args['html']! as String;
        }
        final edits = args['edits'];
        if (edits is List) {
          for (final edit in edits) {
            if (edit is! Map || edit['find'] is! String) continue;
            final from = edit['find'] as String;
            final count = from.isEmpty ? 0 : from.allMatches(html).length;
            if (count != 1) {
              final snippet = from.length > 40
                  ? '${from.substring(0, 40)}…'
                  : from;
              return AgentToolResult.failed(
                '改应用',
                count == 0 ? '找不到：$snippet' : '不唯一（$count 处）：$snippet',
              );
            }
            html = html.replaceFirst(from, '${edit['replace'] ?? ''}');
          }
          if (checkHtml(html) case final reason?) {
            return AgentToolResult.failed('改应用', reason);
          }
        }
        final name = cleanName(args['name']);
        final updated = app.copyWith(
          name: name.isEmpty ? null : name,
          icon: args['icon'] == null ? null : cleanIcon(args['icon']),
          html: html,
        );
        await apps.update(updated);
        final opened = args['open'] != false;
        if (opened) open(updated);
        return AgentToolResult.ok('改好「${updated.name}」', {
          ...summary(updated),
          'opened': opened,
        });
      },
    ),
    AgentTool(
      name: 'open_mini_app',
      description: '打开工具箱里的一个小应用（从底部弹出，主人看完点右上角关闭回到对话）。',
      parameters: {
        'type': 'object',
        'properties': {'id': idParam},
        'required': ['id'],
      },
      run: (args) async {
        final app = await find(args['id']);
        if (app == null) return const AgentToolResult.failed('打开应用', '没有这个应用');
        open(app);
        return AgentToolResult.ok('打开「${app.name}」', summary(app));
      },
    ),
    AgentTool(
      name: 'delete_mini_app',
      description: '从工具箱删除一个小应用，删了不能恢复，只在主人明确要删时用。',
      parameters: {
        'type': 'object',
        'properties': {'id': idParam},
        'required': ['id'],
      },
      run: (args) async {
        final app = await find(args['id']);
        if (app == null) return const AgentToolResult.failed('删应用', '没有这个应用');
        await apps.remove(app.id);
        return AgentToolResult.ok('删除「${app.name}」', {'id': app.id});
      },
    ),
  ];
}
