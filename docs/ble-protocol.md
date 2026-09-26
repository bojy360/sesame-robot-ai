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
| `0003` | Event | Read / Notify | 通知请求的响应和主动事件；Read 返回当前状态 |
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
| `selftest` | — | 舵机电气自检，见下文 |
| `wiggle` | `joint`（`R1`…`L4`） | 让单个舵机在当前角度（未使能时为 90°）附近 ±20° 摆动两次（约 2 秒）后停在原角度，其他舵机不动；立即返回，动作异步执行，可被任何新命令打断 |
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
| `unknown_joint` | `joint` 不是 `R1`…`L4` 或 0–7 |
| `driver_unavailable` | PCA9685 初始化失败，舵机驱动不可用 |

`selftest` 响应：

```json
{"v":1,"id":15,"ok":true,"driver":true,"joints":{"R1":1,"R2":1,"L1":1,"L2":1,"R4":1,"R3":1,"L3":1,"L4":0}}
```

- `driver`：PCA9685 能通过 I2C 读取，且预分频仍是 50 Hz 配置。为 `false` 时说明驱动板掉线或因供电跌落复位，此时 `joints` 全为 0。
- `joints`：每个通道的 PWM 寄存器读回值与固件最后写入值一致为 1。

SG90 舵机没有反馈信号，`selftest` **无法判断舵机是否插好或损坏**。App 的自检流程在电气检查通过后，逐个发送 `wiggle` 并请用户确认舵机确实在动，只有两步都通过才判定为正常。

## 事件（`0003` 通知，无 `id`）

固件主动推送的消息带 `event` 字段、不带 `id`，客户端据此与响应区分。

### `joints`：舵机角度

```json
{"v":1,"event":"joints","a":[135,45,45,135,0,180,0,180]}
```

- `a` 按 PCA9685 通道顺序（CH0–CH7：`R1 R2 L1 L2 R4 R3 L3 L4`）列出固件最后写给每个舵机的逻辑角度（0–180，与串口/H5 的角度含义相同，未含 trim/反向换算）；`-1` 表示该通道输出已关闭。
- 固件每 50 ms 检查一次，角度有变化才推送；客户端订阅 `0003` 通知后立即推送一次当前值。
- App 用它驱动 3D 模型与实物同步。角度是固件发出的指令值，不是舵机的实际位置反馈（SG90 无反馈），舵机卡住或未供电时模型仍会显示指令角度。

直接读取 `0003` 返回当前状态：`{"v":1,"currentCommand":"stand","currentFace":"stand"}`。

## 设备信息（读取 `0004`）

```json
{"v":1,"name":"Sesame-A1B2","model":"sesame","fw":"589da6a","caps":["control","status","selftest","joints"]}
```

`caps` 列出固件支持的能力，App 据此决定显示哪些功能。

## 安全

- BLE 断连时固件自动提交 `stop`。软件停止不能替代在紧急情况下断开舵机电源。
- v1 控制服务不配对、不加密，附近任何设备都可连接控制。加入配网等涉及凭据的功能时，必须使用带加密与身份验证的通道（如 protocomm Security 1/2 + PoP），不得以明文在控制服务上传输 Wi-Fi 密码。
