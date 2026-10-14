# 小蛛桌面宠物（macOS）

原生 Swift（AppKit + WKWebView）桌面宠物：Sesame 机器人的 3D 模型站在桌面上，用 three.js 渲染。能接收手机 App 浅脑的念头和微信消息提醒，目前还不连接实体机器人。

## 功能

- 透明、无边框、置顶的小窗口，所有桌面空间和全屏应用上都可见，不抢焦点。
- 只有机器人本身接收鼠标，窗口其余透明区域的点击会穿透到下面的应用。
- 拖动机器人可移动位置（下次启动时恢复）；单击会随机做一个动作（挥手、卖萌、跳舞等）；右键或菜单栏图标打开菜单（隐藏/显示、回到右下角、退出）。
- OLED 显示与固件相同的表情，待机时会眨眼。
- **自由活动**（菜单里可关闭，默认开启）：启动几秒后开始在整块屏幕上到处走：每次在屏幕可见范围内随机挑一个地方（通常离当前位置 250 点以上，偏向屏幕下半部分），先用固件的 `left`/`right` 原地转向步态转过去，再用 `forward` 步态一路走到那里，窗口平滑加速、减速移动；到了歇几秒，多半接着去下一个地方，有时转过来面向你做个小动作（卖萌、耸肩、鞠躬、挥手、跳舞、摇摆、指向、游泳、俯卧撑、横行）。桌面被当成地面：机器人朝向和它在屏幕上的移动方向一致，往屏幕上方走就是背对你走远，上下走比横着走慢一些（约 25–45 点/秒）。步态按 1.7 倍速播放，地面速度同比例加快，脚步和移动大致匹配（`desk.js` 的 `GAIT_RATE`）。目的地离屏幕边缘留有余量，撞到边缘时会停下。情绪是「困」时只会趴下休息。单击、拖动、收到微信或气泡显示中都会打断或推迟活动。
- **手机浅脑同步**：用 Bonjour 广播 `_sesame-pet._tcp` 服务，同一 Wi-Fi 下的手机 App 会自动连上来（手机端开关在「设置 → 桌面小蛛」）。手机思考时，桌宠头顶的气泡显示等待动画，屏幕显示思考表情；念头产生后在气泡里逐字显示，同时换成对应情绪的说话表情，气泡收起后保持该情绪的表情。手机收到微信消息时（Android，手机端「同步微信」开启），桌宠屏幕显示和机器人相同的消息位图 10 秒，气泡显示「发送人：内容」，每段聊天的第一条挥手。菜单第一行显示手机是否已连接。协议见 [`docs/desk-pet-protocol.md`](../../docs/desk-pet-protocol.md)。首次启动时 macOS 可能询问是否允许查找本地网络设备、是否允许接收传入连接，都需要允许。
- **炸网页**（菜单开关，默认关闭）：装了浏览器扩展「小蛛炸网页」（[`app/browser_sesame/`](../browser_sesame/)）后，勾选它小蛛就停止自由活动、马上开始轰炸，一炮接一炮，取消勾选恢复自由活动。每一炮先向浏览器要一个目标：浏览器在前台时，扩展在当前网页上随机挑一个元素并显示准星，小蛛转身对准它，背上升起大炮，蓄力开炮。炮弹从炮口射出，拖着烟迹划过屏幕落到网页上，元素被炸成碎片飞散；浏览器不在前台时原地等着，每 3 秒再要一次。菜单第二行显示浏览器是否已连接。协议见 [`docs/browser-blast-protocol.md`](../../docs/browser-blast-protocol.md)。
- 不显示 Dock 图标；窗口被完全遮挡或隐藏时暂停渲染，待机时以 30 fps 渲染。

## 构建

需要 macOS 13+ 和 Xcode。打开 `SesamePet.xcodeproj` 运行 `SesamePet` scheme，或在命令行执行：

```bash
xcodebuild -project SesamePet.xcodeproj -scheme SesamePet -configuration Debug -derivedDataPath build build
```

```bash
open build/Build/Products/Debug/SesamePet.app
```

## 结构

| 路径 | 内容 |
|---|---|
| `SesamePet/PetWindow.swift` | 透明置顶面板，轮询鼠标位置决定是否穿透；按页面给的速度移动窗口（自由活动时行走）并在屏幕边缘停下 |
| `SesamePet/PetView.swift` | WKWebView 与其上的鼠标层（拖动、单击、右键菜单），接收页面消息 |
| `SesamePet/BundleSchemeHandler.swift` | 以 `sesame-pet://app/` 提供 app 包内的页面和资源 |
| `SesamePet/AppDelegate.swift` | 菜单栏图标、菜单、位置保存，把手机消息转给页面 |
| `SesamePet/DeskLinkServer.swift` | Bonjour 广播与 WebSocket 服务，接收手机消息 |
| `SesamePet/BrowserLinkServer.swift` | 本机 `127.0.0.1:47821` 的 WebSocket 服务，向浏览器扩展要目标、通知开炮 |
| `SesamePet/ShotOverlay.swift` | 开炮时覆盖屏幕、点击穿透的透明窗口，画炮弹从炮口飞到网页目标的弧线和烟迹 |
| `web/src/desk.js` | 桌宠的 three.js 场景、大炮和自由活动的决策，打包输出到 `SesamePet/Web/`（已提交，构建 App 不需要 Node） |

模型 `sesame_robot.glb`、表情 `faces.json` 和动作 `motions.json` 直接引用 Flutter App 的 `../flutter_sesame/assets/`，不复制。固件表情或动作更新后，先按 Flutter App 的说明重新生成这些文件，再重新构建本 App。

思考气泡直接引用 Flutter App 的 `../flutter_sesame/web_viewer/src/bubble.js`，在打包时一起打进 `desk.js`。`desk.js` 中的关节、OLED 和表情处理沿用 Flutter App 查看器 `../flutter_sesame/web_viewer/src/viewer.js`，修改其中一边时注意同步另一边。

修改 `web/src/` 后重新打包：

```bash
cd web && npm install && npm run build
```

修改 `project.yml`（如增删源文件）后用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 重新生成工程，并一起提交 `SesamePet.xcodeproj`：

```bash
xcodegen generate
```
