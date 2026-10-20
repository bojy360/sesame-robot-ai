import '../toolbox/mini_app.dart';
import '../toolbox/mini_app_sheet.dart';
import 'agent_tool.dart';

/// What a page in the 工具箱 can and cannot do, for the model writing it.
const _htmlRules =
    '完整的单文件 HTML（含 <!doctype html> 和 '
    '<meta name="viewport" content="width=device-width,initial-scale=1">），'
    'CSS 和 JS 都内联，不引用外部脚本、样式和字体；在手机竖屏的 WebView 里打开，'
    '界面简洁好看、按钮够大、文字中文。可以用 fetch 访问允许跨域、无需密钥的公开 API'
    '（天气用 Open-Meteo：先 https://geocoding-api.open-meteo.com/v1/search?name=城市&language=zh '
    '查经纬度，再 https://api.open-meteo.com/v1/forecast 查天气），要处理请求失败；'
    '没有定位权限，要用户输入或记住城市；可用 localStorage 保存数据；'
    '不要用 alert、confirm、prompt，提示写在页面上。代码尽量精简。';

/// Tools for the 工具箱: make, change, open and delete small H5 apps.
/// [open] shows an app the way a tap in the 工具箱 does.
List<AgentTool> toolboxTools({
  required void Function(MiniApp app) open,
  MiniAppStore? store,
}) {
  final apps = store ?? MiniAppStore.shared;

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
          '做一个新的 H5 小应用放进工具箱（像小程序），默认做好就打开给主人看。'
          '主人想要某个工具、小游戏、计算器、天气等时用。html 要求：$_htmlRules',
      busyLabel: '编写应用',
      parameters: {
        'type': 'object',
        'properties': {
          'name': {'type': 'string', 'description': '应用名，2–6 个字'},
          'icon': {'type': 'string', 'description': '一个 emoji 作图标'},
          'html': {'type': 'string'},
          'open': {'type': 'boolean', 'description': '做好后打开，默认 true'},
        },
        'required': ['name', 'icon', 'html'],
      },
      run: (args) async {
        final name = cleanName(args['name']);
        if (name.isEmpty) return const AgentToolResult.failed('做应用', '没有名字');
        if (checkHtml(args['html']) case final reason?) {
          return AgentToolResult.failed('做应用', reason);
        }
        final app = await apps.create(
          name: name,
          icon: cleanIcon(args['icon']),
          html: args['html']! as String,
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
      description: '读取一个小应用的 HTML 和它最近一次打开时的 JS 报错，修改或排查问题前用。',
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
          '修改工具箱里的小应用，改完默认重新打开。小改动用 edits（逐条把 find 原文替换成 replace，'
          'find 要在 HTML 里唯一）；大改动直接给完整的新 html。html 要求同 create_mini_app。',
      busyLabel: '修改应用',
      parameters: {
        'type': 'object',
        'properties': {
          'id': idParam,
          'name': {'type': 'string'},
          'icon': {'type': 'string'},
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
