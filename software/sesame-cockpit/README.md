# Sesame Cockpit：Quest 3 VR 驾驶舱

用 Godot 4.7 做的 Meta Quest 3 VR 驾驶舱：你坐在一台放大 60 倍的小蛛机器人背上的玻璃座舱里。正前方大屏是机器人摄像头的实时画面，左手边是前进/后退推杆，右手边是左右转向操纵杆，**直接用双手（Quest 手部追踪）握拳抓住操作**，不需要手柄（手柄也照样能用），通过 Wi-Fi 控制真实机器人。

## 座舱布局

- **巨型机器人**：座舱下方是 `models/sesame_robot.glb`（与 App 的 3D 模型相同）放大 60 倍的机器人，从侧面和下方能看到它的腿。腿的角度与实物舵机同步（来自 `/api/status` 的 `joints`），机器人走路时它的腿也跟着动。
- **正前方**：4:3 摄像头大屏，显示机器人 OV2640 的 MJPEG 画面（摄像头接在机器人主板上，或者是单独的 ESP32-CAM 摄像头模块，见下文）；默认逆时针旋转 90° 并居中裁切铺满，以适配横向安装的摄像头。没有画面时显示连接状态；屏幕下沿是操作提示。
- **左控制台**：推杆。向前推前进、向后拉后退，松手自动回中。
- **右控制台**：操纵杆。向左或向右扳转向，松手自动回中。
- **仪表台**：左半边是状态屏（连接、画面帧率、驾驶指令、机器人当前动作、云台角度），右半边是机器人全息投影（同样与实物关节同步，底座贴着倾斜的台面，机器人保持直立）。
- **两侧按钮台**：座椅两侧、肩膀高度、推杆和操纵杆的外后方各有一块面朝驾驶员的按钮台（与握杆处隔开约 30 cm，握杆时不挡手），手往身体两侧一伸就能拍到：右手边是红色「挥手」按钮，左手边是蓝色「头控」按钮（头控云台开启时发光）。位置由 `cockpit_builder.gd` 的 `POD_X`/`POD_Y`/`POD_Z` 决定。
- 另有玻璃穹顶、骨架、座椅、地面网格和天空。几何全部由 `scripts/cockpit_builder.gd` 用代码生成，改尺寸和位置直接改该脚本。

## 前置条件

1. 机器人刷入包含 `POST /api/drive` 和 `POST /api/gimbal` 的 ESP-IDF 固件（见 [固件 README](../../firmware/espidf/README.md)）。
2. 用手机 App 通过蓝牙给机器人配好 Wi-Fi；Quest 3 连接**同一个路由器的同一网段**（机器人只支持 2.4 GHz，头显可以连同一路由器的 5 GHz，只要在同一局域网网段即可）。
3. 机器人的视频服务同时只服务一个观看者：使用驾驶舱时关闭手机 App 的摄像头画面，否则驾驶舱会一直显示「摄像头无响应」。ESP32-CAM 摄像头模块也一样。

## 操作

| 操作 | 双手（手部追踪） | Quest 3 手柄 | 桌面测试模式 |
|---|---|---|---|
| 前进 / 后退 | 手掌放到推杆把手上**握拳**，前推/后拉；张开手松开 | 左手靠近推杆按住握把键（Grip）前推/后拉，或左摇杆上/下 | W / S |
| 左转 / 右转 | 手掌放到操纵杆把手上**握拳**，左右扳；张开手松开 | 右手靠近操纵杆按住握把键左右扳，或右摇杆左/右 | A / D |
| 挥手 | 用手拍右手边按钮台上的红色按钮 | 用手柄拍红色按钮 | — |
| 急停 | — | B 或 Y 键 | 空格 |
| 头控云台开/关 | 用手指按一下左手边按钮台上的蓝色「头控」按钮 | A 键，或用手柄碰「头控」按钮 | H |
| 视角回正 | 系统手势：手心朝向自己，捏住拇指和食指不放 | X 键（或长按 Meta 键重新居中） | — |
| 看四周 | 转头 | 转头 | 按住右键拖动 |

- **双手**：在 Quest 设置中打开「手部和身体追踪」，放下手柄后系统会自动切换为手部追踪；驾驶舱里双手显示为高达风格的装甲手套（白色分节手指装甲、深色关节轴、蓝色手背装甲板配黄色散热条、蓝红护腕），食指指尖有一个青色光点，标出戳按钮的位置。手被追踪到时以手为准，拿起手柄后自动改用手柄。
- 握拳判定：四根手指指尖到掌心的平均距离小于 6 cm 算握拳，大于 8 cm 才算张开，半握着不会时抓时放。握拳时手掌要在把手 12 cm 以内才能抓住；在别处握拳不会抓到任何东西。
- 按钮有按压反馈：手指按到时按钮帽下沉并闪亮，手指离开后弹回（带一点回弹）；用键盘或手柄按键触发时按钮也会按下再弹起。按一次只触发一次：手指离开按钮 10 cm（挥手按钮为 16 cm）后才能再次触发。

- 推杆超过约 1/3 行程才开始走；转向杆偏转超过一半才转；两者同时推时偏得多的那个生效（步态不能边走边转）。
- 抓住推杆或操纵杆时手柄会震动一下；拍挥手按钮时两个手柄都会轻震一下。
- **头控云台**：打开后摄像头云台跟着头转（左右转头对应底座转动，抬头低头对应摄像头俯仰），每 50 ms 发送一次 `track` 目标，由固件平滑跟随；同时摄像头大屏离开仪表台、浮在眼前约 1.7 m 处跟着头转（保持水平，歪头不倾斜），始终正对着看画面，并且画在座舱其他部件之上，不会被仪表台或穹顶挡住。关闭时云台回中，大屏平滑回到仪表台上方的原位。
- 进入 VR 时会以当前头部位置作为座位，眼睛高度 1.2 m，坐着或站着用都可以。

## 安全

- **松手即停**：推杆和操纵杆都是弹簧回中，张开手、松开握把键或摇杆就回到中位并发送 `stop`。手部追踪丢失（手移出视野）也算松手。
- **断线自停**：按住时驾驶舱每 200 ms 重发一次 `/api/drive`，机器人 600 ms 收不到就自己停下。所以头显死机、断 Wi-Fi、摘下头显（应用暂停）都会让机器人在 0.6 秒内停止。
- 挥手按钮发送 `/api/command wave`。
- 急停（B/Y 键、空格）会同时发送 `/api/drive stop` 和 `/api/command stop`，打断任何正在执行的动作。
- 这些都是软件停止。控制器、I²C、舵机或供电异常时，断开舵机电源才是可靠的急停方式。首次使用请把机器人架空，确认前后左右方向和停止都正常后再放到地上。

## 连接机器人

驾驶舱启动后先尝试上次保存的机器人地址（`user://cockpit.cfg`），再扫描头显所在 `/24` 网段的全部地址（每次并发 32 个请求 `GET /api/status`，一般 10 秒内完成）。回复中带 `currentCommand` 和 `camera` 字段的就是机器人，找到后记住它的 IP。没找到时每 3 秒重扫；连接中断 15 秒后重新扫描（机器人的 IP 可能变了）。状态屏和大屏会显示当前进度。

与机器人的通信（均为 Wi-Fi HTTP，见 `scripts/robot_link.gd`）：

| 请求 | 频率 | 用途 |
|---|---|---|
| `GET /api/status` | 每 300 ms | 当前动作、关节角度、云台角度；2 秒没有回复视为连接中断 |
| `POST /api/drive {"move":"forward"}` | 按住时每 200 ms | 连续行走，600 ms 看门狗 |
| `POST /api/gimbal {"pan":..,"tilt":..,"track":1}` | 头控时最多每 50 ms，角度变化才发 | 云台跟随头部 |
| `GET :81/stream` | 常连 | MJPEG 画面，在工作线程解码 JPEG，不占渲染帧 |

控制请求和云台请求各用一条 keep-alive 连接，云台的高频请求不会拖慢停止指令。

### 摄像头接在哪里

驾驶舱按 `/api/status` 自动选择视频来源，不需要任何设置：

- 没有 `camIp` 字段：摄像头接在机器人主板上（固件默认），视频取自 `http://<机器人IP>:81/stream`，和以前一样。
- 有 `camIp` 字段：机器人固件选择了 ESP32-CAM 摄像头模块（见 [`firmware/espidf-cam`](../../firmware/espidf-cam/README.md)），视频改取 `http://<camIp>:81/stream`；行走、急停、云台和关节同步仍然发给机器人。`camIp` 为空表示模块未上线，大屏显示「摄像头模块未上线」，模块上线或地址变化后自动重连。状态屏多一行「摄像头 ESP32-CAM <IP>」。

两种方案在机器人固件的 `idf.py menuconfig` → *Sesame robot* → *Camera* 中切换，驾驶舱本身不用改。选择逻辑在 `RobotLink.camera_host_for()`。

## 部署到 Quest 3

项目已包含 Quest 3 导出预设（`export_presets.cfg`：Gradle 构建、OpenXR、Meta 插件、仅 arm64、INTERNET 权限，使用编辑器的 debug keystore 签名）。首次在一台电脑上构建前需要：

1. Godot 4.7.2 的 **4.7.2** 导出模板（编辑器「管理导出模板」下载，版本必须与编辑器一致）。
2. **Godot OpenXR Vendors** 插件 5.1+（GitHub 发布页的 `godotopenxrvendorsaddon.zip`，把其中 `asset/addons/godotopenxrvendors` 放到本项目 `addons/`；该目录不提交到仓库）。它提供 Quest 用的 OpenXR loader，Godot 自带的 Android 模板里没有。
3. 编辑器设置中配置 Android SDK。Godot 4.7 的 Gradle 8.11 不能在 JDK 25 上运行，需要 **JDK 17**（`brew install openjdk@17`）；可以在编辑器设置里把 Java SDK 路径设为 JDK 17，或只对本项目在 `android/build/gradle.properties` 末尾加 `org.gradle.java.home=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`。

命令行构建并安装（Quest 打开开发者模式、USB 连接并允许调试）：

```sh
cd software/sesame-cockpit
godot --headless --xr-mode off --install-android-build-template --export-debug "Quest 3" export/sesame-cockpit.apk
adb install -r export/sesame-cockpit.apk
```

也可以在编辑器右上角「远程调试」一键部署。安装后在头显「应用库 → 未知来源」中打开 Sesame Cockpit；启动时两个手柄都要处于唤醒状态，否则系统会提示需要手柄。

项目已启用 OpenXR（`xr/openxr/enabled`，Local 参考空间），渲染器为 Compatibility（Quest 推荐）。没有检测到头显时自动进入桌面测试模式（`xr/openxr/startup_alert` 已关闭，所以 OpenXR 启动失败时不会弹出阻塞启动的对话框）。

## 测试

```sh
cd software/sesame-cockpit
godot --headless --import
godot --headless --xr-mode off -s tests/run_tests.gd
```

`tests/run_tests.gd` 覆盖 MJPEG 分帧（任意分片、帧内含 NUL、开头有垃圾数据）、驾驶指令映射、握拳判定与徒手抓推杆、头控按钮、按钮按压动画、视频来源选择（机器人或 ESP32-CAM 模块）、头部朝向到云台角度的换算、推杆和操纵杆的抓取、跟手、回弹与方向、模型关节绑定，以及整个场景在桌面模式下的冒烟测试（握住推杆会前进，松手会停，扳动操纵杆会转向）。

`tests/link_test.gd` 连接 127.0.0.1 上的模拟机器人（API 在 8080 端口，分块传输的 MJPEG 在 8081 端口），验证发现机器人、按住时的行走保活、云台和视频解码。它需要另外启动一个模拟服务器，平时不用跑。

两个测试带 `--xr-mode off`，跳过 OpenXR 初始化。

## 文件

| 文件 | 内容 |
|---|---|
| `main.tscn`、`scripts/main.gd` | 入口：OpenXR/桌面模式、手柄输入、急停、状态显示 |
| `scripts/cockpit_builder.gd` | 座舱与场景几何、材质、灯光 |
| `scripts/grab_lever.gd` | 可抓取、弹簧回中的推杆/操纵杆 |
| `scripts/hand_input.gd` | 手部追踪：掌心位置、握拳判定、食指指尖、装甲手套外观 |
| `scripts/robot_rig.gd` | 按舵机角度驱动 glTF 关节（与 App 3D 查看器同一规则） |
| `scripts/robot_link.gd` | 发现机器人、HTTP 请求队列、行走保活、云台 |
| `scripts/mjpeg_stream.gd`、`scripts/mjpeg_parser.gd` | 摄像头视频流 |
| `scripts/drive_logic.gd` | 操纵量到指令的映射、头部朝向到云台角度 |
| `models/sesame_robot.glb` | App 模型的副本；模型更新后运行 `tools/sync_model.sh` |

## 已知限制

- 机器人只有一个摄像头，画面是平面的，不是立体的。
- 机器人没有里程计，虚拟地面不会随行走移动，只有腿部动作与实物同步。
- 自动发现只扫描头显所在的 `/24` 网段；机器人在其他网段时无法连接。
- 头显上未实机验证：OpenXR 手柄的动作名（`grip`、`primary`、`ax_button`、`by_button`、`haptic`）取自 Godot 默认的动作映射（`openxr_action_map.tres`），其中已包含 Touch 手柄的绑定。
- 手部追踪尚未实机验证：握拳阈值（`hand_input.gd` 的 `CLOSED`/`OPEN`）、按钮触发距离（`main.gd` 的 `HEAD_BUTTON_REACH` 等）按常见手型估计，手大或手小时可能需要微调。
