/// Where Codex looks for personal skills, and the skill's folder name.
const skillName = 'sesame-robot';

/// The `SKILL.md` an outside AI gets: when to use the app, what it can do
/// and how to call it, over MCP or with plain `curl` when MCP is not set up.
String skillMarkdown({required String url, required String token}) =>
    '''
---
name: $skillName
description: 控制主人手机上的「小蛛机器人」App（涂装、设置开关、摄像头、VR）。主人让你操作小蛛、换涂装、开关 App 设置、打开机器人摄像头或 VR 时使用；与小蛛无关的任务不要用。
---

# 小蛛机器人 App

主人手机上的「小蛛机器人」App 开着「对外 Skill」时，在同一 Wi-Fi 下提供 MCP 服务：

- 地址：`$url`
- 认证：请求头 `Authorization: Bearer <令牌>`（令牌在下面的配置里；不要把它发到别处）
- 只在 App 处于前台时可用；连不上时请主人打开 App 并确认手机和电脑在同一 Wi-Fi。

## 能做的事

工具清单以 `tools/list` 为准，目前有：

- 涂装：`get_paint` 查看；`set_paint_preset` 换预设（原厂、熊猫、赛博、迷彩、糖果、黄金、小蛛橙）；`paint_parts` 给部位改颜色（`#rrggbb`）和质感。
- 设置：`get_settings` 查看；`update_settings` 修改浅脑、眼睛、手势动作、仔细看、桌面小蛛同步、DeepSeek 每日上限和最小间隔、自动备份。只给要改的项，没改成的会在 `not_changed` 里说明原因。
- 摄像头：`open_camera`、`close_camera`、`open_vr`（需要机器人已连蓝牙；打开时手机会切到对应页面）。

## 约定

- 不确定现在的状态时先查看（`get_paint`、`get_settings`），再修改。
- 工具返回 `ok: false` 时把 `error` 原样告诉主人，不要反复重试。
- 打开摄像头或 VR 会打断主人手机上正在做的事，主人明确要求时才调用。
- API Key、从备份恢复、开启 DeepSeek 不开放，需要主人在 App 里自己操作。

## 没有配置 MCP 时

用 `curl` 发 JSON-RPC（`tools/list` 列出工具，`tools/call` 调用）：

```bash
curl -s $url \\
  -H 'Authorization: Bearer $token' \\
  -H 'Content-Type: application/json' \\
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_settings","arguments":{}}}'
```
''';

/// The `~/.codex/config.toml` entry for the server.
String codexConfig({required String url, required String token}) =>
    '''
[mcp_servers.$skillName]
url = "$url"
http_headers = { "Authorization" = "Bearer $token" }
''';

/// What 「复制给 Codex」 copies: a request Codex can carry out itself,
/// installing the skill and the MCP server.
String codexInstallPrompt({required String url, required String token}) =>
    '''
请帮我安装「小蛛机器人」skill，让你能控制我手机上的小蛛机器人 App：

1. 把下面 SKILL.md 的内容原样写入 `~/.agents/skills/$skillName/SKILL.md`（目录不存在就创建；已存在就覆盖）。
2. 在 `~/.codex/config.toml` 里加入下面的 MCP 配置；已有 `[mcp_servers.$skillName]` 一节就整节替换，不要动其他内容。
3. 完成后告诉我重启 Codex。配置里有访问令牌，不要把它发到别处。

SKILL.md：

~~~~markdown
${skillMarkdown(url: url, token: token).trimRight()}
~~~~

config.toml：

~~~~toml
${codexConfig(url: url, token: token).trimRight()}
~~~~
''';
