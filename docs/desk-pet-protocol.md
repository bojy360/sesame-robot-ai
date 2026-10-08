# 桌宠同步协议 v1

手机 App 与 macOS 桌面宠物在同一局域网内的通信规范。实现位置：

- 手机：`app/flutter_sesame/lib/desk/desk_pet_protocol.dart`、`desk_pet_link.dart`；微信消息经 `lib/notice/notice_forwarder.dart` 发出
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
| `notice` | `title`、`text`、`bitmap`、`wave` | 收到微信消息提醒且手机端开启「同步微信」时（仅 Android） | 屏幕显示 `bitmap` 10 秒，期间收到 `brain`/`thought` 引起的表情变化会替换它；气泡显示「`title`：`text`」；`wave` 为 `true` 且没在做其他动作时挥手。挥手的表情不覆盖消息位图 |

- `phase`：`off`、`loading`、`idle`、`thinking`、`speaking`，与手机 3D 查看器的大脑状态相同。
- `mood`：浅脑情绪名，与固件表情同名，见 `app/flutter_sesame/lib/brain/mind_state.dart` 的 `moodFaces`。
- `text`：`thought` 中为念头文字（不超过 40 字）；`notice` 中为微信通知的正文。
- `title`：微信通知标题（发送人或群名）。
- `bitmap`：与 BLE `notice` 相同的 128×64 单色位图（image2cpp 格式，1024 字节），标准 base64 编码。
- `wave`：与发给机器人的规则相同，距上一条消息超过 30 秒的第一条为 `true`。消息的去重和合并也与机器人一致，但两边各自独立判断，机器人没连上时桌宠照样收到。

```json
{"v":1,"type":"hello"}
{"v":1,"type":"brain","phase":"thinking","mood":"happy"}
{"v":1,"type":"thought","text":"主人今天好像很忙，我先自己溜达一圈。","mood":"happy"}
{"v":1,"type":"notice","title":"张三","text":"晚上吃啥","bitmap":"AAAA…","wave":true}
```

## 安全

- v1 不加密、不认证。局域网内任何设备都能广播同名服务，接收手机发出的念头和微信消息，也能连上桌宠显示任意文字。不传记忆、聊天记录或任何凭据；微信消息只传通知栏里能看到的标题和正文。
- 手机可以在「设置 → 桌面小蛛」里分别关闭「同步念头」（整个同步）和「同步微信」。在不信任的网络（公司、公共 Wi-Fi）上应关闭「同步微信」。
