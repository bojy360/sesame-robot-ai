# 桌宠同步协议 v1

手机 App 与 macOS 桌面宠物在同一局域网内的通信规范。实现位置：

- 手机：`app/flutter_sesame/lib/desk/desk_pet_protocol.dart`、`desk_pet_link.dart`
- 桌宠：`app/mac_sesame/SesamePet/DeskLinkServer.swift`、`app/mac_sesame/web/src/desk.js`

修改协议时必须同时更新本文档和两端，不兼容时递增 `v`。

## 发现与连接

- 桌宠用 Bonjour 广播服务类型 `_sesame-pet._tcp`，服务名为 Mac 的电脑名，TXT 记录 `v=1`。
- 手机浏览该类型，解析出地址和端口后建立 WebSocket 连接 `ws://<地址>:<端口>/`（优先 IPv4）。手机是客户端，桌宠是服务端。
- 桌宠同一时间只保留一个手机连接，新连接会替换旧连接。
- 连接断开后，手机重新开始浏览，找到服务后重连。手机每 5 秒发送一次 WebSocket ping，连接失效时可以及时发现。

## 消息

每个 WebSocket 文本帧是一个 UTF-8 JSON 对象，都带 `v` 和 `type` 字段。目前只有手机发给桌宠，桌宠不发送消息，收到无法识别的 `type` 时忽略。

| `type` | 其他字段 | 何时发送 | 桌宠的处理 |
|---|---|---|---|
| `hello` | — | 连接后第一条 | 标记为已连接 |
| `brain` | `phase`、`mood` | 连接后立即发一次，之后浅脑阶段或情绪变化时发送 | `thinking` 时气泡显示等待动画、屏幕显示 `brainstorm` 表情；其他阶段收起等待动画，没有正在显示的念头时屏幕显示 `mood` 表情 |
| `thought` | `text`、`mood` | 浅脑产生一条念头时 | 气泡逐字显示 `text`，期间屏幕显示 `talk_<mood>`（`mood` 为 `idle` 时显示 `idle`），气泡收起后回到 `mood` 表情 |

- `phase`：`off`、`loading`、`idle`、`thinking`、`speaking`，与手机 3D 查看器的大脑状态相同。
- `mood`：浅脑情绪名，与固件表情同名，见 `app/flutter_sesame/lib/brain/mind_state.dart` 的 `moodFaces`。
- `text`：念头文字，不超过 40 字。

```json
{"v":1,"type":"hello"}
{"v":1,"type":"brain","phase":"thinking","mood":"happy"}
{"v":1,"type":"thought","text":"主人今天好像很忙，我先自己溜达一圈。","mood":"happy"}
```

## 安全

- v1 不加密、不认证。局域网内任何设备都能广播同名服务来接收手机发出的念头，也能连上桌宠显示任意文字。因此只传念头文字和情绪，不传记忆、聊天记录或任何凭据。
- 手机可以在「设置 → 桌面小蛛」里关闭同步。
