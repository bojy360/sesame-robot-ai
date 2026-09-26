# Sesame BLE 协议 v1

本文档是 App 与 ESP-IDF 固件之间 BLE 通信的唯一规范。实现位置：

- 固件：`firmware/espidf/main/ble_controller.cpp`
- App：`app/flutter_sesame/lib/ble/sesame_ble_protocol.dart`、`ble_robot_controller.dart`

修改协议时必须同时更新本文档、固件和 App，并在不兼容时递增协议版本 `v`。

## 广播

| 字段 | 内容 |
|---|---|
| 广播包 | Flags + 完整 128 位服务 UUID `d9f8b3f0-2c1a-4d4e-9a40-17c3e5310001` |
| 扫描响应 | 完整设备名 `Sesame-XXXX`（XXXX 为蓝牙 MAC 末两字节，便于区分多台机器人） |

App 按服务 UUID 过滤扫描结果，不依赖设备名。固件同一时间只接受一个连接；有手机连接时停止广播，断开后自动恢复广播。

## GATT 服务

UUID 基址为 `d9f8b3f0-2c1a-4d4e-9a40-17c3e531xxxx`，末 4 位为短 ID：

| 短 ID | 名称 | 属性 | 说明 |
|---|---|---|---|
| `0001` | Sesame Control Service | 主服务 | 控制服务 |
| `0002` | Command | Write / Write Without Response | App 写入请求 JSON |
| `0003` | Event | Read / Notify | 通知请求的响应；Read 返回当前状态 |
| `0004` | Info | Read | 设备信息与协议版本 |

后续的 Wi-Fi 配网等功能应作为**独立的 GATT 服务**加入（例如 ESP-IDF 标准的 `wifi_provisioning`/protocomm BLE 服务），不要复用控制服务的特征；能力通过 Info 的 `caps` 声明。

## 传输约定

- 所有载荷为 UTF-8 编码的单个 JSON 对象，一次写入/一次通知即一条完整消息，不分包。
- 请求与响应均不超过 180 字节。客户端连接后必须协商 ATT MTU ≥ 185（Android 由 App 请求 247；iOS 自动协商），否则应拒绝使用。
- 协议版本字段 `v` 当前为 `1`。App 连接后先读取 Info，`v` 不一致时断开并提示更新。
- 字符串值仅允许标识符（不含转义字符）。

## 请求（写入 `0002`）

```json
{"v":1,"id":12,"op":"control","command":"forward"}
```

| 字段 | 必填 | 说明 |
|---|---|---|
| `op` | 是 | 操作名，见下表 |
| `id` | 否 | 0–2³²-1 的整数；响应中原样带回，用于匹配请求 |
| `v` | 否 | 客户端协议版本 |

| `op` | 其他字段 | 说明 |
|---|---|---|
| `control` | `command`、`face`（至少一个） | 与 HTTP `POST /api/command` 语义一致：`command` 为运动命令名（`stop`、`stand`、`forward`、`wave` 等，同串口/H5），`face` 为表情名；两者同时给出时，动作期间显示指定表情 |
| `status` | — | 查询当前状态 |
| `ping` | — | 连通性测试 |

## 响应（`0003` 通知）

每个请求恰好产生一条响应：

```json
{"v":1,"id":12,"ok":true}
{"v":1,"id":13,"ok":true,"currentCommand":"forward","currentFace":"walk"}
{"v":1,"id":14,"ok":false,"error":"unknown_command"}
```

| `error` | 含义 |
|---|---|
| `bad_request` | JSON 缺少 `op`，或 `control` 缺少 `command`/`face` |
| `unsupported_op` | 固件不支持该 `op` |
| `unknown_command` | 运动命令名无效 |
| `unknown_face` | 表情不存在 |
| `display_unavailable` | OLED 不可用 |
| `busy` | 运动队列不可用 |

直接读取 `0003` 返回当前状态：`{"v":1,"currentCommand":"stand","currentFace":"stand"}`。

## 设备信息（读取 `0004`）

```json
{"v":1,"name":"Sesame-A1B2","model":"sesame","fw":"589da6a","caps":["control","status"]}
```

`caps` 列出固件支持的能力，App 据此决定显示哪些功能。

## 安全

- BLE 断连时固件自动提交 `stop`。软件停止不能替代在紧急情况下断开舵机电源。
- v1 控制服务不配对、不加密，附近任何设备都可连接控制。加入配网等涉及凭据的功能时，必须使用带加密与身份验证的通道（如 protocomm Security 1/2 + PoP），不得以明文在控制服务上传输 Wi-Fi 密码。
