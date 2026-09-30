# 小蛛机器人 App UI 设计规范

适用于 `app/flutter_sesame/`。目标只有一个：**界面干净，一眼看懂，少读字**。

主题和通用组件都在 `app/flutter_sesame/lib/ui/`：`app_theme.dart` 放设计 token 和 `AppTheme.dark()`，`widgets.dart` 放共用组件。页面统一引入 `ui/ui.dart`，不要在页面里另写一套样式。

## 1. 文案原则

1. **不写说明文字**。列表项、卡片、页面顶部不放解释性的句子。确实需要解释时，放进分组标题右侧的 `InfoButton`（ⓘ），点开才看到。
2. **副标题只放状态或数值**，不放解释：「已设置」「20 次」「固件 1.2.0」可以，「只保存在本机安全存储中」不行。能放到右侧（`trailing`）就不另起一行。
3. **越短越好**：

   | 类型 | 上限 | 示例 |
   | --- | --- | --- |
   | 页面标题、列表标题、按钮 | 6 字 | 「导出备份」「重新搜索」 |
   | 状态 / 副标题 | 8 字 | 「加载中…」「未设置」 |
   | 空状态 | 8 字 | 「暂无长期记忆」 |
   | Toast | 12 字 | 「已复制」「请先连接蓝牙」 |
   | 确认框正文 | 1 句 | 「当前记忆会被替换」 |
   | 错误 | 1 句 + 原因 | 「读取失败：超时」 |

4. **只在需要用户决定时解释**：有后果的操作（覆盖数据、上传到云端、让舵机转动）在 `confirmAction` 确认框里用一句话说明后果，其余情况不解释。
5. **安全提示不能删**：舵机、供电、接线相关的警告必须保留（见仓库 `AGENTS.md`「安全」），但要压缩成一句话放在确认框里。
6. 用词统一：「连接 / 断开」「加载中…」「暂无」「失败：原因」「请先……」。进行中的状态以「…」结尾。
7. 通用文案使用常量：`connectFirst`（请先连接蓝牙）、`pairingHint`（配对码提示）。

## 2. 字号

一共 5 级，全部来自 `Theme.of(context).textTheme`，**页面里不写 `fontSize`**（3D/视频画面上的浮层除外）。

| Token | 字号 | 用途 |
| --- | --- | --- |
| `titleLarge` | 20 | 极少用，统计大数字可用 `headlineSmall` |
| `titleMedium` | 17 | AppBar 标题、底部面板和对话框标题 |
| `titleSmall` | 15 粗 | 卡片标题 |
| `bodyMedium` / `bodyLarge` | 15 | 正文、列表标题 |
| `bodySmall` | 13 | 次要信息（已自带 `onSurfaceVariant` 颜色） |
| `labelSmall` | 12 | 仅限标签、数字、统计行 |

不使用 12 以下的字号。

## 3. 间距与圆角

- 间距只用 `Spacing`：`xs 4`、`sm 8`、`md 12`、`lg 16`、`xl 24`、`xxl 32`。页面左右边距 16。
- 圆角只用 `Radii`：`sm 8`（标签、进度条）、`md 12`（输入框、Toast）、`lg 16`（卡片、底部面板、抽屉）。

## 4. 颜色

- 只用 `ColorScheme`（以品牌橙 `brandColor` 为种子，深色主题）。
- 状态色：成功 / 已连接用 `colorScheme.success`，错误用 `colorScheme.error`，未激活用 `colorScheme.outline`。不写 `Colors.green`、`Colors.greenAccent` 等硬编码颜色。
- 颜色不单独表达含义，配合图标（如 `bluetooth_connected`）。

## 5. 组件

| 场景 | 组件 |
| --- | --- |
| 设置类列表的分组 | `SectionHeader('标题', trailing: InfoButton(...))` + `ListTile` |
| 数据卡片 | `SectionCard(title:, trailing:, child:)` |
| 需要解释的功能 | `InfoButton(title:, text:)` |
| 空列表、等待中 | `EmptyState(icon:, text:, busy:, action:)` |
| 页面内错误 | `ErrorBanner(text, actionLabel:, onAction:)` |
| 结果提示 | `showToast(context, '…')` |
| 有后果的操作 | `confirmAction(context, title:, message:, confirm:, destructive:)` |
| 进入下一页 | `trailing: chevron` |

列表项规则：

- 左侧图标 + 标题；状态值放 `trailing`，进入下一页再加 `chevron`。
- 开关用 `SwitchListTile`，副标题只在状态有意义时出现（如「加载中…」），平时为空。
- 页面级忙碌状态用 AppBar 底部的 `LinearProgressIndicator`，不在列表底部放转圈。

## 6. 按钮层级

每个区域最多一个主按钮：

1. `FilledButton`：主操作（「确定」「恢复」「连接」）。危险操作用 `destructive: true` 或 `colorScheme.error` 背景（如「停止」）。
2. `FilledButton.tonal`：次要但常用的操作（「现在整理」「重新搜索」）。
3. `OutlinedButton` / `TextButton`：取消、辅助操作。
4. 图标按钮必须带 `tooltip`（也是无障碍标签）。

## 7. 检查清单

提交 UI 改动前自查：

- [ ] 没有新增解释性副标题或段落；解释都在 ⓘ 或确认框里。
- [ ] 没有写死 `fontSize`、`Colors.xxx`、零散的 `EdgeInsets` 数字（优先用 `Spacing`）。
- [ ] 空状态、错误、Toast 都用了 `ui/` 里的组件。
- [ ] 文案符合第 1 节的长度上限。
- [ ] 运行 `dart format lib test`、`flutter analyze`、`flutter test`。
