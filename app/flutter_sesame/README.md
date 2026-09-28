# Sesame 控制器 App

Flutter 移动端控制器，通过蓝牙 BLE 控制 `firmware/espidf` 固件（Arduino 固件没有 BLE，不受支持）。机器人不再开热点；它的 Wi-Fi 通过 App 蓝牙配网接入家里的路由器。

## 使用

1. 烧录 `firmware/espidf` 并开机。
2. 打开 App，点首页左上角的蓝牙图标，扫描并连接 `Sesame-XXXX`，图标变绿。
3. 首页底部「动作」抽屉发送方向、站立、停止、休息和其他动作；点模型屏幕切换表情。
4. 需要 Wi-Fi 时，在蓝牙连接页点「Wi-Fi 配网」（见下文）。

App 内置的 3D 查看器由本机 `127.0.0.1` 的 HTTP 服务提供，所以 Android 仍保留 `INTERNET` 权限和明文流量配置。

## 首页 3D 模型

App 的主要功能都在首页。左上角是蓝牙入口（灰色未连接、绿色已连接），右上角是「摄像头」入口（摄像机图标）和「机器人信息」入口（ⓘ 图标），中间是可动的机器人 3D 模型，可拖动旋转、双指缩放；底部「动作」抽屉默认收起，点开后左侧是方向键（前进、后退、左转、右转，中间是站立），右侧从上到下是红色「停止」、「休息」和「模型姿态」（三个按钮一样大），下方是一排可横向滑动的其他动作按钮，都通过蓝牙发送。前进、后退、转向每次走固定步数，点一下即可。「模型姿态」页可以按舵机角度摆模型（仅模型，不控制机器人），「站立」「休息」与固件 `stand` / `rest` 的角度一致，用于装配时对照实物。

### 模型与关节

`assets/models/sesame_robot.glb` 由 Blender 装配文件 `sesame机器人_原始组件装配.blend` 用 `tool/export_model.py` 导出：

- 原装配从 STEP 导入时用了 -0.001 缩放，整体是镜像；导出时沿 X 轴翻回，使 +Y 为前方（OLED 和顶盖缺口一侧），R 侧腿在右。
- 从每个 SG90 网格中找出输出花键轴，在轴上放 `Joint_<关节名>` 节点：髋关节绕竖直轴带动大腿、膝关节舵机和脚；膝关节舵机轴固定在大腿末端，舵机本体和脚一起绕水平轴转。
- 装配姿态即固件站立姿态。关节在逻辑角 `a` 时绕节点局部轴旋转 `sign × (a − 站立角)`；`sign` 按「休息（全部 90°）时大腿横向、脚水平朝外」确定，与 `docs/build-guide/assets/sesame-angle-guide.png` 一致。关节名、站立角和 `sign` 写在 glTF extras 中。
- 蓝牙连接后，固件通过 `joints` 事件实时推送 8 个舵机的指令角度，首页模型会跟随机器人的每个动作同步转动（模型按 SG90 速度插值）。这是固件发出的指令角度，不是实测位置：舵机未供电、卡住或损坏时，模型仍显示指令角度。Wi-Fi 控制模式暂不同步。
- 模型只模拟舵机角度，机身固定不动，不模拟重力和着地。舵机的微调（trim）和反向设置不在模型中体现。

修改模型后用 Blender 4.2+ 重新导出（`--preview DIR` 可额外渲染站立/休息预览图）：

```sh
Blender -b <sesame机器人_原始组件装配.blend> --python tool/export_model.py -- assets/models/sesame_robot.glb
```

### 模拟屏幕与表情

模型头部的 OLED（0.96" 128×64）上叠加了一块模拟屏幕，显示与固件相同的表情位图和帧率（待机表情会随机眨眼）。点击模型上的屏幕会弹出「切换表情」菜单，列出心情表情和各动作表情的预览：

- 首页：蓝牙已连接时通过 BLE `control` 的 `face` 发送给机器人，成功后模型屏幕同步切换；未连接时只切换模型屏幕（仅预览）。
- 「模型姿态」页：只切换模型屏幕；动作模拟时屏幕随固件时间线切换表情。

模型屏幕显示的是 App 最后一次设置的表情。固件目前不推送表情变化，从首页动作抽屉发送动作后机器人自动切换的表情不会同步到模型屏幕。

表情数据 `assets/viewer/faces.json` 由 `web_viewer/export_faces.mjs` 从 `firmware/face-bitmaps.h`（位图）和 `firmware/espidf/main/face_controller.cpp`（帧率）生成，查看器打包时（`npm run build`）自动重新生成。**修改固件表情后需重新打包查看器。**

### 动作模拟

「模型姿态」页的「动作模拟」列出固件全部 19 个动作（站立、休息、前进、后退、左右转、挥手、跳舞等），点击即在模型上按固件时序回放，同时显示当前表情；「关节角度」可逐个调舵机角度。两者都只驱动模型，不控制机器人。

动作时间线 `assets/motions/motions.json` 不是手写的：`firmware/espidf/tools/motion_timeline/export.sh` 在电脑上编译固件原版 `motion_controller.cpp`，用虚拟时钟执行每个动作并记录每次舵机写入。时序为固件默认值（帧间隔 100 ms、走路 10 步、舵机错开 20 ms）；通过 H5 修改过这些设置的机器人，实际节奏会不同。**修改固件动作后必须重新运行该脚本。**

### 3D 查看器

模型由 three.js 渲染，源码在 `web_viewer/src/`，打包输出到 `assets/viewer/`（已提交，App 构建不需要 Node）。App 在本机 `127.0.0.1` 起一个只提供查看器页面、脚本、表情数据和模型文件的 HTTP 服务供 WebView 加载，不依赖网络。修改查看器后重新打包：

```sh
cd web_viewer && npm install && npm run build
```

### 舵机自检

通过蓝牙连接后：

1. **点击模型上的舵机**：对应舵机小幅来回摆动约 2 秒（模型中亮黄色），在弹出的面板中点「动了」标绿、「没动」标红，也可「再摆一次」。拖动模型仍用于旋转视角，只有短按才会触发测试；首次测试前会提示安全注意事项。
2. **连接时自动检查**：每次蓝牙连上后，App 请固件检查 PCA9685 驱动板和 8 个通道的寄存器，失败的通道在模型中标红并提示；驱动板无响应时全部标红。

SG90 没有反馈信号，点击测试时的人工确认是判断舵机是否接好、能否转动的唯一依据。点击测试会让舵机转动，开始前请接通舵机电源并把机器人放稳或托在手中。3D 模型中舵机与关节的对应关系由 `tool/export_model.py` 按舵机与腿部零件的距离确定，材质命名为 `Servo_<关节名>`。

## 机器人信息

首页右上角的 ⓘ 图标进入「机器人信息」，显示蓝牙连接状态、设备名、固件版本，以及机器人当前的 Wi-Fi 连接状态、网络名称、IP 地址（可一键复制，用于在浏览器打开 H5 控制页或 `/capture` 拍照）和信号强度。Wi-Fi 配网入口在「蓝牙连接」页。网络状态通过加密的蓝牙配网服务读取（`wifi.status`），首次进入时手机会弹出蓝牙配对窗口，需要输入机器人屏幕上的 6 位数字；已配对过的手机不会再弹出。未连接蓝牙时只提示先连接。

## 摄像头画面

点首页右上角的摄像机图标，会在图标下方弹出一个带箭头的小气泡窗口显示机器人 OV2640 摄像头的实时画面，不跳转页面。拖动气泡左下角的斜线手柄可自由调整宽高（右边缘和箭头位置固定），调整后的大小在本次 App 运行期间保留；气泡不会遮挡操作：打开期间仍可点击首页其他按钮、控制机器人，点气泡外部不会关闭；只有点右上角 × 才关闭并停止视频流，点「全屏」图标切换到全屏页面。「机器人信息」页中的「摄像头画面」直接打开全屏页面。画面支持双指缩放，左下角显示机器人 IP 和帧率。气泡实现在 `lib/camera/camera_popover.dart`，视频区域组件 `CameraStreamView` 在 `lib/camera/camera_stream_page.dart`，两处共用。

- App 先通过蓝牙读取机器人的 IP（同「机器人信息」，首次需要蓝牙配对），然后通过 **局域网 HTTP** 拉取固件在 `http://<机器人IP>:81/stream` 提供的 MJPEG 视频流。视频不走蓝牙，手机必须和机器人连接同一个 Wi-Fi。
- 需要烧录带摄像头支持的 ESP-IDF 固件并接好摄像头；固件同一时间只服务一个观看者，第二台手机要等第一台退出后才能看到画面。
- MJPEG 解析在 `lib/camera/mjpeg_parser.dart`，按 JPEG 起止标记切帧。Android 依赖已有的 `INTERNET` 权限和明文流量配置；iOS 在 `Info.plist` 中声明了 `NSLocalNetworkUsageDescription` 和 `NSAllowsLocalNetworking`，首次打开时系统会询问是否允许访问本地网络，需选择允许。

## 石头剪刀布

> [!NOTE]
> 石头剪刀布入口暂时隐藏，首页右上角已改为「机器人信息」。代码仍保留在 `lib/rps/`，恢复入口时在 `lib/home_page.dart` 的 AppBar `actions` 中重新添加 `RpsPage` 按钮即可。

原先首页右上角的手掌图标进入「石头剪刀布」，用手机前置摄像头和机器人猜拳（首次进入会请求相机权限）：

1. 把手机立在面前，让手出现在画面中。左上角实时显示识别到的手势和置信度。
2. 点「开始」，屏幕依次显示「石头」「剪刀」「布！」。在「布！」出现后 1.5 秒内出手并保持不动，同一手势连续识别到 3 帧才算数；没识别到会提示再来一次。
3. 机器人的手在倒数开始前就随机定好。识别到你的手的那一刻，机器人在自己的 OLED 屏幕上亮出它的手（手势图案加「石头」「剪刀」「布」字样），手机只显示你的手、胜负和比分。

手势由 [MediaPipe Gesture Recognizer](https://ai.google.dev/edge/mediapipe/solutions/vision/gesture_recognizer) 在手机本地识别，不联网：握拳是石头，剪刀手（✌️）是剪刀，张开手掌是布，其他手势不计。模型文件是 `assets/models/gesture_recognizer.task`（Google 官方 float16 版本）；原生识别代码在 Android 的 `android/app/src/main/kotlin/com/example/flutter_sesame/GestureChannel.kt` 和 iOS 的 `ios/Runner/GesturePlugin.swift`，通过 `sesame/gesture` 通道与 Dart 通信。Android release 构建依赖 `android/app/proguard-rules.pro` 保留 MediaPipe、protobuf 和 Flogger 的类名，删掉会导致模型加载失败。

机器人的反应都通过 BLE `control` 发送：倒数时显示「思考」表情；亮手用表情 `rps_rock` / `rps_scissors` / `rps_paper`，停留 2.5 秒后机器人赢了跳舞（`dance`，开心表情），你赢了耸肩（`shrug`，难过表情），平局显示惊讶表情；没识别到手势时不亮手，显示困惑表情。这三个手势表情需要烧录包含它们的 ESP-IDF 固件，旧固件会返回 `unknown_face`。未连接蓝牙时也能玩，此时机器人的手改在手机上显示。动作会让舵机转动，玩之前把机器人放稳。

## 蓝牙 BLE 控制

BLE 控制需要烧录本仓库的 ESP-IDF 固件。点击首页左上角的蓝牙图标进入「蓝牙连接」页：App 自动按服务 UUID 扫描附近的 Sesame 机器人（设备名 `Sesame-XXXX`），点击列表项即可连接；连接成功后返回首页，图标变绿；首页动作抽屉的按钮和表情切换都走 BLE。在同一页面可以断开或重新扫描。

通信遵循 [Sesame BLE 协议 v1](../../docs/ble-protocol.md)：请求为 JSON（如 `{"id":1,"op":"control","command":"forward"}`），语义与 `POST /api/command` 相同，固件通过通知返回 `ok` 或错误码。App 连接后会读取设备信息并校验协议版本。BLE 连接断开时，固件自动提交 `stop`。

Android 12 及以上需要授予“附近设备”权限，Android 11 及以下扫描时需要定位权限；iOS 首次使用时会请求蓝牙权限。

## Wi-Fi 配网

蓝牙连接后，在「蓝牙连接」页点「Wi-Fi 配网」：

1. 首次进入时，手机弹出蓝牙配对窗口，输入**机器人屏幕上显示的 6 位数字**（没有屏幕时，数字也打印在串口日志 `BLE pairing passkey`）。配对后链路加密，以后无需再配对。
2. 选择扫描到的网络（或「其他网络」手动输入名称），输入密码，等待连接结果。成功后显示机器人的局域网地址，可用浏览器打开 H5 页面。
3. 「忘记」清除机器人保存的网络。

机器人只支持 2.4 GHz 网络。网络名称和密码只通过配网服务传输，该服务要求加密且经过配对码验证的连接；控制服务仍无需配对。如果在手机系统设置里删除了配对，再次进入配网时会重新配对。Wi-Fi 密码保存在机器人的 NVS 中（未启用 NVS 加密）。

## 开发

```sh
cd app/flutter_sesame
flutter pub get
flutter test
flutter run
```

iOS 的 MediaPipe（`MediaPipeTasksVision`）只提供 CocoaPods 版本，所以 `ios/Podfile` 在 Swift Package Manager 之外额外引入它，最低系统版本为 iOS 15。构建时 Flutter 会自动运行 `pod install`，需要本机已安装 CocoaPods。构建时出现「project still has CocoaPods integration」的迁移提示是预期的，不要按提示移除 CocoaPods。

> 安全提示：App 的「停止」是软件停止。控制器、I2C 总线、舵机或供电异常时，断开伺服电源才是可靠的机械急停方式。
