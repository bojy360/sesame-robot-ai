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
| `0005` | OTA Data | Write Without Response | 固件升级二进制分片：`[offset:u32 LE][payload]`，不返回通知 |

Wi-Fi 配网是**独立的 GATT 服务**（见下文「Wi-Fi 配网服务」），不复用控制服务的特征；能力通过 Info 的 `caps` 声明。

## 传输约定

- 所有载荷为 UTF-8 编码的单个 JSON 对象，一次写入/一次通知即一条完整消息，不分包。
- 请求与响应均不超过 180 字节。客户端连接后必须协商 ATT MTU ≥ 185（Android 由 App 请求 247；iOS 自动协商），否则应拒绝使用。
- 协议版本字段 `v` 当前为 `1`。App 连接后先读取 Info，`v` 不一致时断开并提示更新。
- 字符串值仅允许标识符（不含转义字符）；`notice` 的 `data` 例外，为标准 base64。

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
| `notice` | `at`、`data` | 写入提示位图的一段：`data` 为 base64（解码后 1–90 字节），写到字节偏移 `at`（0–1023）处；`at` 为 0 时先清空位图。位图为 128×64 单色，image2cpp 格式（逐行、每字节 8 个水平像素、高位在左，1 为点亮），共 1024 字节，按 90 字节分 12 段发送 |
| `notice.show` | `ms`、`command`（均可选） | 在 OLED 上显示已写入的位图 `ms` 毫秒（默认 10000，限定在 1000–60000）后回到待机表情；期间任何表情请求都会替换它。给出 `command` 时同时执行该运动命令且不改变屏幕，但机器人正在执行其他动作时跳过运动 |
| `canvas.clear` | `bg`（可选，默认 0） | 开始一幅 16×16 像素画：画布全部填成背景色 `bg`（RGB 整数 0–16777215，如 `2763306` 即 `#2A2A2A`），屏幕切到画布并一直保持，直到 `canvas.show` 到时或任何表情请求 |
| `canvas` | `rgb`、`p` | 把 `p` 列出的格子涂成 `rgb`（RGB 整数）。`p` 为十六进制字符串，每格两位、为格子序号 `y*16+x`（如 `"0011ff"` 为 (0,0)、(1,1)、(15,15)），1–56 格；擦除时涂背景色。屏幕被表情替换后，下一次 `canvas` 会重画整幅 |
| `canvas.show` | `ms`（可选） | 再显示画布 `ms` 毫秒（默认 10000，限定在 1000–60000），然后回到待机表情 |
| `canvas.close` | — | 屏幕正在（或即将）显示画布时回到待机表情；正在显示其他表情时不改变屏幕 |
| `gimbal` | `pan`、`tilt`、`dpan`、`dtilt`、`vpan`、`vtilt`、`track`（均可选） | 摄像头云台，见下文 |
| `face.style` | `style`（可选：`classic` / `color`） | 屏幕表情套装：`classic` 为 128×64 单色位图，`color` 为 240×240 彩屏的程序化彩色动画表情（仅 `faceStyle` 能力）。给出 `style` 时切换并保存到机器人 NVS（重启后保留），立即重画当前表情；提示、画布和配对码不受影响。响应带 `faceStyle`（当前套装）。没有彩色版本的表情（猜拳手势）在 `color` 下仍显示位图 |
| `cam.screen` | `on`（可选：`0` / `1`） | 摄像头画面投屏到机器人彩屏（仅 `camScreen` 能力）：`1` 开启、`0` 关闭；不传 `on` 则只查询当前状态。开启后固件在 240×240 ST7789 彩屏上居中裁切显示实时摄像头画面，暂停待机表情；关闭后回到待机表情。响应带 `on`（布尔值） |
| `roam` | `on`（可选：`0` / `1`） | 自主自由模式（`roam` 能力）：`1` 开启、`0` 关闭；不传 `on` 则只查询当前状态。开关保存在机器人 NVS 中，开启后 ESP32 按随机规则自主溜达与表演动作并切换表情，BLE 断连、手机 App 关闭或断电重启后仍保持自由模式，直到手机再次发送 `roam: 0` 取消；电量过低（`battery_low`）时暂停，供电恢复后继续。响应带 `on`（布尔值） |
| `art.info` | — | 查询彩屏固件 SPIFFS 中已同步的像素画图库状态（仅 `art` 能力），返回 `ver`（版本号）、`count`（幅数）、`crc`（CRC32） |
| `art.begin` | `size`、`crc` | 开始原子上传新的 `SART` v1 像素画图库（写入临时文件），`size` 为总字节数（最大 128 KB），`crc` 为 body 部分的标准 CRC32 |
| `art.write` | `at`、`data` | 顺序写入图库分片：`at` 为字节偏移，`data` 为 base64 编码字节（1–90 字节） |
| `art.commit` | — | 校验已写入临时文件的长度与 CRC32 后原子替换生效，自由模式下固件会按一定概率停下并在彩屏上逐笔画出其中一幅，返回 `ver`、`count`、`crc` |
| `ota.begin` | `size`、`crc` | 开始离线蓝牙固件升级（仅 `ota` 能力）：停止运动并准备写入备用 OTA 分区，`size` 为镜像字节数，`crc` 为标准 CRC32；响应带 `window`（推荐同步窗口字节数，默认 `8192`） |
| `ota.sync` | — | 查询固件已连续写入的字节偏移，返回 `written`（字节数）与 `active`（会话是否有效）；App 每发送一个窗口的 `0005` 二进制分片后调用一次，若发生丢包则从 `written` 处重发 |
| `ota.commit` | — | 校验总长度与 CRC32 后切换启动分区并约 500 ms 后重启；新固件在 BLE 启动后调用 `esp_ota_mark_app_valid_cancel_rollback()`，启动失败时由 bootloader 自动回滚 |
| `ota.abort` | — | 中止当前固件升级会话并丢弃未提交数据（BLE 断连时固件也会自动中止） |
| `time.sync` | `ts`、`tz`（可选） | 同步设备系统时间（仅 `clock` 能力）：`ts` 为当前 Unix 秒级时间戳，`tz` 为本地时区相对 UTC 的偏移秒数（如东八区 `28800`，保存在 NVS 供 Wi-Fi SNTP 复用） |
| `battery` | — | 读取电池和充电芯片状态（仅 `battery` 能力），见下文 |
| `ping` | — | 连通性测试 |

## 响应（`0003` 通知）

每个请求恰好产生一条响应：

```json
{"v":1,"id":12,"ok":true}
{"v":1,"id":13,"ok":true,"currentCommand":"forward","currentFace":"walk","faceStyle":"color"}
{"v":1,"id":14,"ok":false,"error":"unknown_command"}
```

| `error` | 含义 |
|---|---|
| `bad_request` | JSON 缺少 `op`，或 `control` 缺少 `command`/`face`，或 `notice` 的 `at`/`data` 无效，或 `canvas` 的 `rgb`/`p` 无效 |
| `unsupported_op` | 固件不支持该 `op` |
| `unknown_command` | 运动命令名无效 |
| `unknown_face` | 表情不存在 |
| `display_unavailable` | 屏幕不可用 |
| `unsupported_style` | 屏幕不支持该表情套装（OLED 只有 `classic`） |
| `busy` | 运动队列不可用 |
| `unknown_joint` | `joint` 不是 `R1`…`L4` 或 0–7 |
| `driver_unavailable` | 舵机 PWM 驱动初始化失败 |
| `battery_low` | 电池电量过低，舵机已关闭，运动命令（`stop`、`off` 除外）、`wiggle` 和 `gimbal` 一律拒绝，充电后自动恢复 |
| `battery_unavailable` | 主板上没有 BQ25798 充电芯片（`battery` 请求） |
| `ota_failed` | 固件升级写入或切换分区失败 |
| `crc_mismatch` | `ota.commit` 校验 CRC32 不一致 |
| `size_mismatch` | `ota.commit` 校验已写入长度与 `size` 不一致 |

`selftest` 响应：

```json
{"v":1,"id":15,"ok":true,"driver":true,"joints":{"R1":1,"R2":1,"L1":1,"L2":1,"R4":1,"R3":1,"L3":1,"L4":0}}
```

- `driver`：SuperMini 直连时表示 MCPWM 初始化成功。PCA9685 模式下表示设备能通过 I2C 读取且预分频仍是 50 Hz 配置，为 `false` 时 `joints` 全为 0。
- `joints`：SuperMini 直连时，舵机通道的比较器和输出发生器初始化成功为 1。PCA9685 模式下，通道 PWM 寄存器读回值与最后写入值一致为 1。

SG90 舵机没有反馈信号，`selftest` 无法判断舵机是否插好或损坏。App 在驱动检查通过后，逐个发送 `wiggle` 并请用户确认舵机确实在动。

`gimbal` 请求与响应：

```json
{"v":1,"id":16,"op":"gimbal","vpan":60}
{"v":1,"id":16,"ok":true,"pan":90,"tilt":90}
```

- `pan`（底座）和 `tilt`（摄像头）为绝对角度 0–180，90 为中位。逻辑角度增大时云台向左转、向上仰。SuperMini 直连接 GPIO17/18，PCA9685 默认接 CH11/15。
- `dpan`、`dtilt` 为相对当前目标角度的步进，-30～30（可为负）；该轴输出关闭时从 90 开始计算。
- `vpan`、`vtilt` 为转动速度（度/秒），-180～180，正值向左/向上，`0` 为停止。速度命令在最后一次收到后 500 ms 失效并减速停住，客户端按住方向键时须持续重发（App 每 150 ms 一次），松开时发送 `0`。
- `track` 为 `1` 时，本次的 `pan`、`tilt` 是连续目标流中的一个采样（App 的 VR 头控约每 40 ms 发送一次）：固件不走下面的移动曲线，而用时间常数 60 ms 的一阶低通紧跟目标（最高 360 度/秒），把 1° 的目标跳变平滑成连续运动。
- 同一轴上优先级为绝对角度 > 步进 > 速度；什么都不给则只查询角度。
- 固件以 50 Hz（每个舵机 PWM 周期一次）平滑驱动云台，加速度限制为 800 度/秒²。绝对角度和步进以最高 120 度/秒移动并在目标处减速停下，因此转动速度不受 BLE 往返时延影响。
- 角度会被限定在固件配置的范围内（默认水平 0–180、俯仰 70–115，即低头 20°、抬头 25°），响应中的 `pan`、`tilt` 是此刻已发给舵机的指令角度（运动中仍在变化），`-1` 表示该轴输出关闭（上电后直到第一次云台命令前）。
- 云台独立于腿部动作：`stop`、`off` 不会移动或关闭云台；BLE 断连时云台就地停住。
- 同样的字段也可通过 Wi-Fi 的 `POST /api/gimbal` 发送（见 `firmware/espidf/README.md`，VR 驾驶舱使用），两者共用固件中的同一段解析代码。
- 数值越界（绝对值 >180、步进超过 ±30 或速度超过 ±180）返回 `bad_request`。舵机驱动不可用返回 `driver_unavailable`。

`battery` 响应字段和 `battery` 事件相同：

```json
{"v":1,"id":17,"ok":true,"bat":true,"pct":76,"mv":7820,"ma":-850,"usb":false,"charge":"none","level":"ok","fault":0,"stale":false}
```

## 事件（`0003` 通知，无 `id`）

固件主动推送的消息带 `event` 字段、不带 `id`，客户端据此与响应区分。

### `joints`：舵机角度

```json
{"v":1,"event":"joints","a":[135,45,45,135,0,180,0,180]}
```

- `a` 按关节顺序 `R1 R2 L1 L2 R4 R3 L3 L4` 列出固件最后写给每个舵机的逻辑角度（0–180，与串口/H5 的角度含义相同，未含 trim/反向换算）。`-1` 表示该通道输出已关闭。
- 固件每 50 ms 检查一次，角度有变化才推送；客户端订阅 `0003` 通知后立即推送一次当前值。
- App 用它驱动 3D 模型与实物同步。角度是固件发出的指令值，不是舵机的实际位置反馈（SG90 无反馈），舵机卡住或未供电时模型仍会显示指令角度。

### `battery`：电池（仅 `battery` 能力）

```json
{"v":1,"event":"battery","bat":true,"pct":76,"mv":7820,"ma":-850,"usb":false,"charge":"none","level":"ok","fault":0,"stale":false}
```

固件每秒读一次主板上的 BQ25798 充电芯片（I2C 地址 0x6B，和 PCA9685 共用 GPIO8/9）。`pct`、`charge`、`level`、`usb`、`bat`、`fault`、`stale` 有变化时推送，否则每 10 s 推送一次；客户端订阅 `0003` 通知后立即推送一次。没有充电芯片的主板（V3、SuperMini 接线）不声明 `battery` 能力，也不推送。

| 字段 | 含义 |
|---|---|
| `bat` | 是否接着电池；为 `false` 时 `pct` 为 0，`level` 恒为 `ok`（只靠 USB 供电） |
| `pct` | 估算电量 0–100：电池电压减去电流乘以 0.2 Ω（电池内阻和线阻）得到静置电压，约 8 s 平滑后按单节锂电池开路电压曲线换算；电池供电时只降不升（换了更满的电池除外），充满（`charge` 为 `done`）时为 100。走动时会有几个百分点的起伏，只作参考 |
| `mv` | 电池端电压，mV |
| `ma` | 电池电流，mA，正为充入、负为放出 |
| `usb` | USB-C 输入电源正常（PG_STAT） |
| `charge` | `none` 未充电、`pre` 预充（涓流）、`fast` 恒流快充、`taper` 恒压（含补充充电）、`done` 已充满 |
| `level` | `ok`；`low`：静置电压低于每节 3.60 V（约 10 %），只提示；`critical`：静置电压低于每节 3.40 V（约 3 %），或电池供电时端电压连续 3 次（3 s）低于每节 3.20 V。进入 `critical` 时固件停止动作、关闭全部舵机（腿和云台）、显示 `sleepy` 表情，之后拒绝运动（`battery_low`），直到静置电压回到每节 3.65 V 以上 |
| `fault` | 充电芯片故障标志：`FAULT_Status_0`（去掉 IBAT 调节标志）左移 8 位或上 `FAULT_Status_1`，0 为正常，非 0 时对照 BQ25798 规格书 |
| `stale` | 连续 5 次读不到芯片，其他字段是最后一次的读数；此时保持原来的 `level`，不会因为读不到而锁定或解锁 |

固件不改充电参数（电流、电压仍由主板上的 PROG 电阻决定），只喂充电芯片的看门狗、打开电池放电电流检测（EN_IBAT）和单次 ADC 转换；ESP32 停止运行 40 s 后芯片自动回到默认设置。电量估算和阈值未经实物验证。

直接读取 `0003` 返回当前状态：`{"v":1,"currentCommand":"stand","currentFace":"stand","faceStyle":"classic","roam":false}`。

## 设备信息（读取 `0004`）

```json
{"v":1,"name":"Sesame-A1B2","model":"sesame","fw":"589da6a","caps":["control","status","selftest","joints","wifi","notice","gimbal","canvas","roam","faceStyle"]}
```

`caps` 列出固件支持的能力，App 据此决定显示哪些功能（`notice`：支持 `notice` / `notice.show` 提示屏；`gimbal`：支持摄像头云台；`canvas`：屏幕可同步显示 16×16 像素画，240×240 彩屏铺满整屏显示原色，128×64 OLED 居中显示 64×64 单色版；`roam`：支持 `roam` 固件端自主自由模式；`art`：彩屏固件支持通过 `art.*` 同步 16×16 彩色像素画图库到 SPIFFS 并在自由模式中离线逐笔播放；`ota`：支持通过 `ota.*` 与 `0005` 特征进行离线蓝牙固件升级；`clock`：支持 `clock` 桌面时钟表情（持久化在 NVS，动作结束后自动返回时钟）及 `time.sync` 蓝牙校时；`faceStyle`：屏幕为 240×240 彩屏，可用 `face.style` 切换彩色表情，OLED 固件不声明；`camScreen`：支持 `cam.screen` 将摄像头画面投屏到 240×240 彩屏，OLED 固件不声明；`battery`：主板有 BQ25798 充电芯片，支持 `battery` 请求和事件）。

## Wi-Fi 配网服务

| 短 ID | 名称 | 属性 | 说明 |
|---|---|---|---|
| `0010` | Sesame Wi-Fi Provisioning Service | 主服务 | 配网服务 |
| `0011` | Wi-Fi Request | Write（需加密 + 认证） | 写入配网请求 JSON，最长 256 字节，客户端可用长写 |
| `0012` | Wi-Fi Event | Read / Notify（需加密 + 认证） | 响应与事件；Read 返回 `wifi.status` 事件 |

**安全**：两个特征都要求加密且经过 MITM 认证的链路。首次访问触发 LE Secure Connections 配对：机器人为 DisplayOnly 设备，在 OLED 上显示随机 6 位配对码（同时打印在串口日志），用户在手机系统弹窗中输入。配对结果（bond）持久保存，之后自动加密。控制服务不要求配对。

请求与控制服务格式相同（`v`、`id`、`op`），字符串可使用 JSON 转义：

| `op` | 其他字段 | 说明 |
|---|---|---|
| `wifi.status` | — | 返回当前状态字段 |
| `wifi.scan` | — | 立即响应；随后逐个推送 `wifi.ap` 事件，最后推送 `wifi.scan` |
| `wifi.connect` | `ssid`（1–32 字节）、`password`（开放网络省略或留空，否则 8–64 字节） | 保存并连接；立即响应，结果通过 `wifi.status` 事件推送 |
| `wifi.forget` | — | 删除保存的网络并断开 |
| `cam.ota` | — | 仅 ESP32-CAM 摄像头模块配置（有 `camIp`）。机器人生成一次性 32 位十六进制令牌，经加密的 ESP-NOW 链路授权模块接受一次固件上传（2 分钟内有效），并在响应中返回：`{"v":1,"id":7,"ok":true,"token":"9f…"}`。App 随后把固件 `POST` 到 `http://<camIp>/ota`，请求头 `X-Ota-Token` 带上令牌，见 [`firmware/espidf-cam/README.md`](../firmware/espidf-cam/README.md)。令牌只经过这条要求配对码认证的链路 |

状态字段（响应与 `wifi.status` 事件相同）：

```json
{"v":1,"event":"wifi.status","state":"connected","ssid":"Home","ip":"192.168.1.23","rssi":-52,"reason":0}
```

- `state`：`unconfigured`（未配网）、`connecting`、`connected`、`disconnected`（曾连上后断开，每 10 秒自动重连）、`failed`（新网络连续 3 次失败，等待新凭据）。
- `reason`：最近一次 ESP-IDF `wifi_err_reason_t`，例如 `15`/`202`/`204` 多为密码错误，`201` 找不到网络，`210`/`211` 加密方式不兼容。
- `camIp`：仅当固件配置为 ESP32-CAM 摄像头模块（`CONFIG_SESAME_CAMERA_REMOTE`）时出现，是摄像头模块的局域网地址，模块未上线时为空字符串；地址、模块 Wi-Fi 状态变化或模块上下线时固件会主动推送一次 `wifi.status`。同时出现的还有：`camLink`（机器人最近 10 秒内收到过模块经认证的状态报告，即主从链路已建立）、`camWifi`（模块自己的 Wi-Fi 状态，取值 `unconfigured`/`connecting`/`connected`/`failed`，仅在 `camLink` 为 `true` 时有意义）、`camRssi`（模块的信号强度，dBm）。没有该字段时摄像头接在机器人主板上，`/capture` 和 `:81/stream` 由 `ip` 提供；有该字段时由 `camIp` 提供（端点相同），客户端不要再回退到 `ip`。

  ```json
  {"v":1,"event":"wifi.status","state":"connected","ssid":"Home","ip":"192.168.1.23","rssi":-52,"reason":0,"camIp":"192.168.1.40","camLink":true,"camWifi":"connected","camRssi":-61}
  ```

扫描事件：

```json
{"v":1,"event":"wifi.ap","ssid":"Home","rssi":-48,"secure":true}
{"v":1,"event":"wifi.scan","count":5}
```

每个 SSID 只报告信号最强的一条，按信号从强到弱，最多 16 个；隐藏网络不列出（可用 `wifi.connect` 手动输入）。超过当前 MTU 的通知会被丢弃而不是截断。

| 新增 `error` | 含义 |
|---|---|
| `invalid_credentials` | `ssid` 或 `password` 长度不合法 |
| `camera_offline` | `cam.ota`：摄像头模块未和机器人建立链路 |

## 安全

- BLE 断连时固件自动提交 `stop`（显式开启自主「自由模式」`roam` 时例外，固件会保持自由模式继续运行，云台仍就地停住）。软件停止不能替代在紧急情况下断开舵机电源。
- v1 控制服务不配对、不加密，附近任何设备都可连接控制。Wi-Fi 凭据只能通过要求加密与配对码认证的配网服务传输，不得出现在控制服务上。
- Wi-Fi 密码保存在机器人 NVS 中（默认未加密）；对外发布的设备应启用 flash 与 NVS 加密。
