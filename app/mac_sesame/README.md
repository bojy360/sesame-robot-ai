# 小蛛桌面宠物（macOS）

原生 Swift（AppKit + WKWebView）桌面宠物：Sesame 机器人的 3D 模型站在桌面上，用 three.js 渲染。目前只有桌宠本体，还不连接实体机器人。

## 功能

- 透明、无边框、置顶的小窗口，所有桌面空间和全屏应用上都可见，不抢焦点。
- 只有机器人本身接收鼠标，窗口其余透明区域的点击会穿透到下面的应用。
- 拖动机器人可移动位置（下次启动时恢复）；单击会随机做一个动作（挥手、卖萌、跳舞等）；右键或菜单栏图标打开菜单（隐藏/显示、回到右下角、退出）。
- OLED 显示与固件相同的表情，待机时会眨眼。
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
| `SesamePet/PetWindow.swift` | 透明置顶面板，轮询鼠标位置决定是否穿透 |
| `SesamePet/PetView.swift` | WKWebView 与其上的鼠标层（拖动、单击、右键菜单），接收页面消息 |
| `SesamePet/BundleSchemeHandler.swift` | 以 `sesame-pet://app/` 提供 app 包内的页面和资源 |
| `SesamePet/AppDelegate.swift` | 菜单栏图标、菜单、位置保存 |
| `web/src/desk.js` | 桌宠的 three.js 场景，打包输出到 `SesamePet/Web/`（已提交，构建 App 不需要 Node） |

模型 `sesame_robot.glb`、表情 `faces.json` 和动作 `motions.json` 直接引用 Flutter App 的 `../flutter_sesame/assets/`，不复制。固件表情或动作更新后，先按 Flutter App 的说明重新生成这些文件，再重新构建本 App。

`desk.js` 中的关节、OLED 和表情处理沿用 Flutter App 查看器 `../flutter_sesame/web_viewer/src/viewer.js`，修改其中一边时注意同步另一边。

修改 `web/src/` 后重新打包：

```bash
cd web && npm install && npm run build
```

修改 `project.yml`（如增删源文件）后用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 重新生成工程，并一起提交 `SesamePet.xcodeproj`：

```bash
xcodegen generate
```
