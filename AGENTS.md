# Sesame Robot 协作指南

## 仓库结构

- `firmware/`：机器人的 Arduino/ESP32 固件。
- `hardware/`：CAD、PCB、BOM 和可打印部件的源文件。
- `docs/`：装配与接线文档及其图片资源。
- `docs/sesame-robot-reference.md`：原始 Sesame Robot 项目说明的参考归档；用于了解历史设计和资料位置，当前硬件配置仍以根目录 `README.md` 为准。
- `software/sesame-studio/`：基于 Python/Tkinter 的动画编辑工具。
- `app/flutter_sesame/`：用于控制机器人的 Flutter 移动端 App；默认通过 ESP-IDF 固件的 SoftAP 和 HTTP API 通信。

## 工作约定

- 将改动限定在相关子系统内；除非任务明确需要，不要混合提交生成资源、硬件二进制文件和源代码改动。
- 保持既有文件格式和命名，因为文档会通过路径引用图片、CAD、STL 和固件资源。
- 修改面向用户的流程、前置条件、接线步骤或软件命令时，同步更新相应的 README。
- 除非任务明确要求，不要手动编辑已发布的 CAD、STL、Gerber 或其他二进制制造文件。
- App 与固件的控制协议变更必须同步修改 `app/flutter_sesame/README.md`；当前 App 使用 `GET /api/status`、与 H5 相同的 `GET /cmd`（运动）和 `POST /api/command`（表情），默认地址为 `http://192.168.4.1`。ESP-IDF 另提供 BLE GATT 控制服务（设备名 `Sesame-XXXX`），协议规范见 `docs/ble-protocol.md`，BLE 协议变更须同步修改该文档、固件与 App；BLE 断连必须提交 `stop`。
- 修改 ESP-IDF 固件的动作序列（`motion_controller.cpp`）或默认时序后，运行 `firmware/espidf/tools/motion_timeline/export.sh` 重新生成 App 的 `assets/motions/motions.json`。
- 机器人 AP 为 `Sesame-Controller`。App 访问的是本地 HTTP 服务；不要在未同时更新移动端平台配置的情况下移除 Android 的 `INTERNET` 权限或明文流量配置。

## 验证

- 修改文档后，验证本地 Markdown 链接和引用资源的路径。
- 修改 Sesame Studio 后，在其目录中运行 `python sesame_studio.py`；如可使用桌面显示环境，操作并验证受影响的界面流程。
- 修改 Flutter App 后，在 `app/flutter_sesame/` 中运行 `dart format lib test`、`flutter analyze` 和 `flutter test`；只有实际连接机器人并执行控制命令后，才能声称完成端到端硬件验证。
- 修改固件后，遵循 `firmware/README.md` 中的构建和烧录流程；未实际连接目标开发板和机器人时，不要声称已完成硬件验证。

## 安全

- 接线、电池、舵机和供电相关改动属于安全关键事项：除非有可靠资料支持修正，否则应保留电压、极性和电流限制警告。
- 修改校准值、引脚映射或运动限制时，清楚说明受影响的硬件版本及已完成的验证。
