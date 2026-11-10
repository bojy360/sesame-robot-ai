# Sesame Robot 协作指南

## 仓库结构

- `firmware/`：机器人的 Arduino/ESP32 固件。
- `firmware/espidf-cam/`：可选的摄像头从设备固件（ESP32S3-CAM 或 ESP32-CAM，按 `idf.py set-target` 选择）；与 `firmware/espidf/` 通过 `firmware/components/sesame_camlink/` 共用 ESP-NOW 链路协议，修改协议时两边要一起编译。
- `hardware/`：CAD、PCB、BOM 和可打印部件的源文件。
- `docs/`：装配与接线文档及其图片资源。
- `docs/sesame-robot-reference.md`：原始 Sesame Robot 项目说明的参考归档；用于了解历史设计和资料位置，当前硬件配置仍以根目录 `README.md` 为准。
- Sesame Studio 动画编辑工具已由上游拆分到独立仓库 [dorianborian/sesame-studio](https://github.com/dorianborian/sesame-studio)，本仓库不再包含。
- `app/flutter_sesame/`：用于控制机器人的 Flutter 移动端 App；通过 ESP-IDF 固件的 BLE 服务控制，并通过 BLE 为机器人配网。
- `app/mac_sesame/`：原生 Swift 的 macOS 桌面宠物，用 three.js 在透明置顶窗口中渲染机器人模型；模型、表情和动作数据直接引用 `app/flutter_sesame/assets/`。
- `app/browser_sesame/`：Chrome 扩展「小蛛炸网页」，桌宠自由活动时向它要目标并开炮，炸飞网页上的元素。

## 工作约定

- 将改动限定在相关子系统内；除非任务明确需要，不要混合提交生成资源、硬件二进制文件和源代码改动。
- 保持既有文件格式和命名，因为文档会通过路径引用图片、CAD、STL 和固件资源。
- 修改面向用户的流程、前置条件、接线步骤或软件命令时，同步更新相应的 README。
- 除非任务明确要求，不要手动编辑已发布的 CAD、STL、Gerber 或其他二进制制造文件。
- App 只通过 BLE 与 ESP-IDF 固件通信（设备名 `Sesame-XXXX`），协议规范见 `docs/ble-protocol.md`；BLE 协议变更须同步修改该文档、固件、App 与 `app/flutter_sesame/README.md`。BLE 断连必须提交 `stop`。Wi-Fi 凭据只能经由要求加密和配对码认证的配网服务传输，不得放到控制服务或明文通道。
- App 界面遵循 `docs/app-ui-guidelines.md`：使用 `lib/ui/` 的主题和组件，不写解释性说明文字，文案尽量短。
- 修改 ESP-IDF 固件的动作序列（`motion_controller.cpp`）或默认时序后，运行 `firmware/espidf/tools/motion_timeline/export.sh` 重新生成 App 的 `assets/motions/motions.json`。
- 手机 App 与 macOS 桌宠之间的局域网同步协议见 `docs/desk-pet-protocol.md`；修改时须同步更新该文档、`app/flutter_sesame/lib/desk/` 与 `app/mac_sesame/`（Swift 服务端和 `web/src/desk.js`）。
- macOS 桌宠与浏览器扩展之间的本机协议见 `docs/browser-blast-protocol.md`；修改时须同步更新该文档、`app/browser_sesame/` 与 `app/mac_sesame/`（`BrowserLinkServer.swift` 和 `web/src/desk.js`）。
- 手机 App 对外提供的 MCP 服务（设置页「对外 Skill」）见 `docs/mcp-skill.md`；修改传输、认证或复制给 AI 的安装文本时须同步更新该文档与 `app/flutter_sesame/lib/agent/`。App 内对话与对外 Skill 共用 `lib/agent/app_tools.dart` 的工具列表；不要把 API Key、从备份恢复等高风险操作做成工具。
- ESP-IDF 固件不再开热点，Wi-Fi 仅作为 STA 连接经 BLE 配网的路由器，H5 页面在机器人的局域网地址提供；Arduino 固件仍使用 `Sesame-Controller` 热点。App 的 3D 查看器依赖本机 `127.0.0.1` HTTP 服务，不要移除 Android 的 `INTERNET` 权限或明文流量配置。

## 验证

- 修改文档后，验证本地 Markdown 链接和引用资源的路径。
- 修改 Sesame Studio 后，在其目录中运行 `python sesame_studio.py`；如可使用桌面显示环境，操作并验证受影响的界面流程。
- 修改 Flutter App 后，在 `app/flutter_sesame/` 中运行 `dart format lib test`、`flutter analyze` 和 `flutter test`；只有实际连接机器人并执行控制命令后，才能声称完成端到端硬件验证。
- 修改固件后，遵循 `firmware/README.md` 中的构建和烧录流程；未实际连接目标开发板和机器人时，不要声称已完成硬件验证。

## 安全

- 接线、电池、舵机和供电相关改动属于安全关键事项：除非有可靠资料支持修正，否则应保留电压、极性和电流限制警告。
- 修改校准值、引脚映射或运动限制时，清楚说明受影响的硬件版本及已完成的验证。
