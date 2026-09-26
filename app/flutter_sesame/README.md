# Sesame 控制器 App

Flutter 移动端控制器，适配当前 ESP-IDF 与 Arduino 固件的 HTTP API。

## 使用

1. 烧录 `firmware/espidf` 并开机。
2. 手机连接 `Sesame-Controller` Wi-Fi，密码 `12345678`。
3. 打开 App，保留默认地址 `http://192.168.4.1`，点击检测连接。
4. 使用方向、动作、表情和紧急停止控制机器人。

方向、动作、站立和停止沿用 H5 控制器的 `GET /cmd` 协议，因此可兼容两套现有固件。表情使用固件提供的 `POST /api/command` 接口。固件以后接入局域网时，直接把地址改成机器人的 IP 或域名。Android 已允许访问机器人本地 HTTP 服务。

## 首页 3D 模型

App 底部有「首页」和「控制」两个 Tab。首页显示可动的机器人 3D 模型，可拖动旋转、双指缩放。右上角「模型姿态」页可以按舵机角度摆模型（仅模型，不控制机器人），「站立」「休息」与固件 `stand` / `rest` 的角度一致，用于装配时对照实物。

### 模型与关节

`assets/models/sesame_robot.glb` 由 Blender 装配文件 `sesame机器人_原始组件装配.blend` 用 `tool/export_model.py` 导出：

- 原装配从 STEP 导入时用了 -0.001 缩放，整体是镜像；导出时沿 X 轴翻回，使 +Y 为前方（OLED 和顶盖缺口一侧），R 侧腿在右。
- 从每个 SG90 网格中找出输出花键轴，在轴上放 `Joint_<关节名>` 节点：髋关节绕竖直轴带动大腿、膝关节舵机和脚；膝关节舵机轴固定在大腿末端，舵机本体和脚一起绕水平轴转。
- 装配姿态即固件站立姿态。关节在逻辑角 `a` 时绕节点局部轴旋转 `sign × (a − 站立角)`；`sign` 按「休息（全部 90°）时大腿横向、脚水平朝外」确定，与 `docs/build-guide/assets/sesame-angle-guide.png` 一致。关节名、站立角和 `sign` 写在 glTF extras 中。
- 蓝牙连接后，固件通过 `joints` 事件实时推送 8 个舵机的指令角度，首页模型和「控制」页顶部的模型会跟随机器人的每个动作同步转动（模型按 SG90 速度插值）。这是固件发出的指令角度，不是实测位置：舵机未供电、卡住或损坏时，模型仍显示指令角度。Wi-Fi 控制模式暂不同步。
- 模型只模拟舵机角度，机身固定不动，不模拟重力和着地。舵机的微调（trim）和反向设置不在模型中体现。

修改模型后用 Blender 4.2+ 重新导出（`--preview DIR` 可额外渲染站立/休息预览图）：

```sh
Blender -b <sesame机器人_原始组件装配.blend> --python tool/export_model.py -- assets/models/sesame_robot.glb
```

### 3D 查看器

模型由 three.js 渲染，源码在 `web_viewer/src/`，打包输出到 `assets/viewer/`（已提交，App 构建不需要 Node）。App 在本机 `127.0.0.1` 起一个只提供这三个文件的 HTTP 服务供 WebView 加载，不依赖网络。修改查看器后重新打包：

```sh
cd web_viewer && npm install && npm run build
```

### 舵机自检

通过蓝牙连接后：

1. **点击模型上的舵机**：对应舵机小幅来回摆动约 2 秒（模型中亮黄色），在弹出的面板中点「动了」标绿、「没动」标红，也可「再摆一次」。拖动模型仍用于旋转视角，只有短按才会触发测试；首次测试前会提示安全注意事项。
2. **连接时自动检查**：每次蓝牙连上后，App 请固件检查 PCA9685 驱动板和 8 个通道的寄存器，失败的通道在模型中标红并提示；驱动板无响应时全部标红。

SG90 没有反馈信号，点击测试时的人工确认是判断舵机是否接好、能否转动的唯一依据。点击测试会让舵机转动，开始前请接通舵机电源并把机器人放稳或托在手中。3D 模型中舵机与关节的对应关系由 `tool/export_model.py` 按舵机与腿部零件的距离确定，材质命名为 `Servo_<关节名>`。

## 蓝牙 BLE 控制

BLE 控制需要烧录本仓库的 ESP-IDF 固件。点击控制页右上角的蓝牙图标进入「蓝牙连接」页：App 自动按服务 UUID 扫描附近的 Sesame 机器人（设备名 `Sesame-XXXX`），点击列表项即可连接；连接成功后返回控制页，方向、动作、停止和表情按钮改走 BLE。在同一页面可以断开或重新扫描。

通信遵循 [Sesame BLE 协议 v1](../../docs/ble-protocol.md)：请求为 JSON（如 `{"id":1,"op":"control","command":"forward"}`），语义与 `POST /api/command` 相同，固件通过通知返回 `ok` 或错误码。App 连接后会读取设备信息并校验协议版本。BLE 连接断开时，固件自动提交 `stop`。

Android 12 及以上需要授予“附近设备”权限，Android 11 及以下扫描时需要定位权限；iOS 首次使用时会请求蓝牙权限。

## 开发

```sh
cd app/flutter_sesame
flutter pub get
flutter test
flutter run
```

> 安全提示：App 的“紧急停止”是软件停止。控制器、I2C 总线、舵机或供电异常时，断开伺服电源才是可靠的机械急停方式。
