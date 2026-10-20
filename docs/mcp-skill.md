# 对外 Skill（MCP）协议 v1

手机 App 把应用级 agent 的工具通过 MCP 提供给电脑上的 AI（Codex、Claude Code 等），让它们像 App 内的「小蛛」对话一样控制 App。实现位置：

- 工具：`app/flutter_sesame/lib/agent/app_tools.dart`（App 内对话与对外 Skill 共用的工具列表）及同目录下各 `*_tools.dart`
- 服务：`app/flutter_sesame/lib/agent/mcp_server.dart`
- 复制给 AI 的安装文本：`app/flutter_sesame/lib/agent/skill_export.dart`
- 设置页：`app/flutter_sesame/lib/settings/skill_section.dart`

修改协议、认证方式或安装文本时必须同时更新本文档和上述代码。新增或修改工具不需要改协议，`tools/list` 会自动带上。

## 传输

- MCP Streamable HTTP，无状态：不发 `Mcp-Session-Id`，不提供 SSE 流，每个请求直接返回 `application/json`。
- 地址 `http://<手机局域网 IPv4>:8765/mcp`，监听所有 IPv4 接口。设置页显示的地址取自 Wi-Fi 接口（`wlan*`/`en*`），没有时取其他私有网段地址。
- 只有设置页「对外 Skill」开着、且 App 在前台时运行；App 进入后台（`paused`）时关闭监听，回到前台后重新监听。开关状态存于数据库设置项 `skill_server_enabled`，默认关闭。

| 请求 | 响应 |
|---|---|
| 路径不是 `/mcp` | 404 |
| 带 `Origin` 头（浏览器请求，防 DNS 重绑定） | 403 |
| 缺少或错误的 `Authorization: Bearer <令牌>` | 401，带 `WWW-Authenticate: Bearer` |
| 非 `POST` | 405，`Allow: POST` |
| 请求体超过 256 KB | 413 |
| 请求体不是 JSON | 400，JSON-RPC 错误 `-32700` |
| JSON-RPC 通知（没有 `id`） | 202，无响应体 |
| JSON-RPC 请求 | 200，JSON-RPC 响应 |

## 认证

- 令牌是 32 个随机字节的 base64url（无填充，43 个字符），由 `Random.secure()` 生成，保存在系统安全存储（`flutter_secure_storage` 键 `skill_token`），首次加载时生成。
- 服务端用常数时间比较令牌。设置页「重置令牌」立即生成新令牌，旧令牌随即失效。
- 局域网内是明文 HTTP，同一网络中能抓包的设备可以看到令牌。设置页的 ⓘ 和本文档都写明这一点。

## 方法

| 方法 | 结果 |
|---|---|
| `initialize` | `protocolVersion`：客户端版本在 `2025-06-18`、`2025-03-26`、`2024-11-05` 中时原样返回，否则返回 `2025-06-18`；`capabilities: {"tools": {"listChanged": false}}`；`serverInfo`：`name` 为 `sesame-robot`；`instructions` 为一段使用说明 |
| `ping` | `{}` |
| `tools/list` | 每个工具的 `name`、`description`，以及 `inputSchema`（即工具的 JSON Schema 参数） |
| `tools/call` | `content` 为一条 `text`，内容是工具结果的 JSON（成功为 `{"ok":true,…}`，失败为 `{"ok":false,"error":"…"}`）；`isError` 为 `!ok` |

- `tools/call` 缺少 `name` 或工具不存在时返回 JSON-RPC 错误 `-32602`；其他不支持的方法返回 `-32601`；不是 JSON-RPC 2.0 请求时返回 `-32600`。
- 工具自身失败（参数不对、蓝牙没连等）不算协议错误，作为 `isError: true` 的结果返回，让 AI 读到原因。
- 每次 `tools/call` 写一条执行记录，类型 `skill_call`（“对外 Skill”），不计入 DeepSeek 预算。

## 不开放的能力

与 App 内对话相同：API Key、从备份恢复、开启 DeepSeek 都没有对应工具，需要用户在 App 里操作。打开摄像头和 VR 会把手机切到对应页面；新建、修改或打开工具箱小应用会在手机上弹出它。

## 安装到 Codex

设置页「复制给 Codex」复制一段请求，交给 Codex 执行即可，内容包括：

1. 写入 `~/.agents/skills/sesame-robot/SKILL.md`：frontmatter 带 `name` 和 `description`，正文说明能做的事、使用约定，以及不配 MCP 时用 `curl` 发 JSON-RPC 的写法。
2. 在 `~/.codex/config.toml` 中加入（或整节替换）：

```toml
[mcp_servers.sesame-robot]
url = "http://192.168.1.23:8765/mcp"
http_headers = { "Authorization" = "Bearer <令牌>" }
```

3. 提示用户重启 Codex。

手机 IP 变化或令牌重置后，需要重新复制并交给 Codex。
