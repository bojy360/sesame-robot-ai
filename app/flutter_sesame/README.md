# Sesame 控制器 App

Flutter 移动端控制器，适配当前 ESP-IDF 与 Arduino 固件的 HTTP API。

## 使用

1. 烧录 `firmware/espidf` 并开机。
2. 手机连接 `Sesame-Controller` Wi-Fi，密码 `12345678`。
3. 打开 App，保留默认地址 `http://192.168.4.1`，点击检测连接。
4. 使用方向、动作、表情和紧急停止控制机器人。

方向、动作、站立和停止沿用 H5 控制器的 `GET /cmd` 协议，因此可兼容两套现有固件。表情使用固件提供的 `POST /api/command` 接口。固件以后接入局域网时，直接把地址改成机器人的 IP 或域名。Android 已允许访问机器人本地 HTTP 服务。

## 首页 3D 模型

App 底部有「首页」和「控制」两个 Tab。首页用 `model_viewer_plus`（WebView + `<model-viewer>`，脚本随包内置，无需联网）显示 `assets/models/sesame_robot.glb`，可拖动旋转、双指缩放。Android 因此要求最低 API 24，并依赖已开启的明文流量配置访问本机 `127.0.0.1` 资源服务。

该 GLB 由 Blender 装配文件 `sesame机器人_原始组件装配.blend` 导出：只导出当前装配场景，舵机网格减面，丢弃未使用的贴图，整体约 7 万面、4 MB。修改模型后用 Blender 4.2+ 重新导出：

```sh
Blender -b <sesame机器人_原始组件装配.blend> --python tool/export_model.py -- assets/models/sesame_robot.glb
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
