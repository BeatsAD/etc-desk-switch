# ETC 桌面开关 — 代理协作说明 (AGENTS.md)

## 模块结构
```text
ETCDeskSwitch/
├── Makefile                  # 一键 build / test / preview / doctor / run
├── Resources/
│   ├── Info.plist            # 应用元数据与蓝牙使用描述
│   └── AppIcon.icns          # 应用图标
├── scripts/build.sh          # swiftc 零依赖编译与 ad-hoc 签名脚本
└── Sources/
    ├── Models/
    │   ├── AppConfig.swift   # 数据模型、ActionProfile、validate() 校验
    │   └── ConfigStore.swift # 配置读写、150ms 防抖异步落盘、跨进程热重载通知
    ├── Services/
    │   ├── TimeHelper.swift          # 时间格式化与周期判定
    │   ├── TriggerEvaluator.swift    # 信号触发、冷却防抖、智能分流、漏卡判定
    │   ├── NoteStore.swift           # Markdown 锚点插入与行模板格式化
    │   ├── InstalledAppScanner.swift # 本机应用扫描与 NSCache 异步图标预热
    │   ├── SystemController.swift    # CoreAudio 毫秒级静音、隐藏/置顶、锁屏、异步快捷指令/Shell
    │   └── AppStore.swift            # 状态中心、蓝牙监听、反馈 Toast、外部配置热重载
    ├── UI/
    │   ├── DesignTokens.swift     # 视觉常量、StatusPill、SettingLabel、FeedbackToastView
    │   ├── HoverTooltip.swift     # NSTrackingArea + 独立 NSPanel 悬浮提示控制器与 InfoTip
    │   ├── PopoverView.swift      # 菜单栏面板（344pt，3 模式铺满、融合快捷键卡片、折叠动态条）
    │   ├── PreferencesView.swift  # 4 标签偏好设置（设备 / 快捷键 / 打卡 / 提醒）
    │   ├── RecordEditorView.swift # 内置 Markdown 打卡记录编辑器
    │   └── AppDelegate.swift      # 菜单栏、毛玻璃 KeyablePanel 与窗口策略
    └── CLI/
        ├── CLIHandler.swift  # 机器可读 CLI、doctor、离线测试与离屏快照渲染器
        └── main.swift        # CLI / GUI 统一入口
```

## 常用命令
在 `app/ETCDeskSwitch/` 目录下执行（或使用 `make -C app/ETCDeskSwitch <target>`）：
- `make build`：编译 Swift 模块并签名输出到 `build/ETC 桌面开关.app`。
- `make test`：运行 `--self-test`、`--ui-test` 及全部只读/干跑 CLI JSON 契约校验。
- `make preview`：无头导出 `dark` / `light` 两套界面 PNG 快照到 `.build/previews/`。
- `make doctor`：运行环境、配置、目录权限、锁屏 API 与 CoreAudio 健康检查。
- `make run`：重启 `build/ETC 桌面开关.app`。

## CLI JSON 契约
二进制路径：`build/ETC 桌面开关.app/Contents/MacOS/ETCDeskSwitch`
所有子命令传入 `--json` 时返回统一信封：
```json
{ "ok": true, "command": "<cmd>", "data": { ... }, "durationMs": 3 }
```
- 退出码：`0` 成功，`1` 执行或校验失败，`2` 参数错误。
- 修改配置的子命令（`profile use`、`mode set`、`checkin add`）会通过 `DistributedNotificationCenter` 发送 `local.etc.obu.deskswitch.configDidChange`，运行中的 GUI 会自动热重载并提示。

## 无障碍与自动化标识符 (Accessibility Identifiers)
- 菜单栏面板：`etc.popover.{deviceName,settingsButton,skipCooldownButton,restoreButton,modePicker,emptyRulesButton,missedBadge,primaryActionButton,profileMenu,makeupButton,editorButton,logsToggle,monitoringToggle,quitButton}`
- 偏好设置：`etc.settings.tabView`、`etc.settings.device.*`、`etc.settings.boss.*`、`etc.settings.note.*`、`etc.settings.reminder.*`
- 记录编辑器：`etc.editor.{unsavedBadge,insertTimestampButton,openExternalButton,saveButton,textView}`
- 通用反馈：`etc.common.feedbackToast`

## 安全与隐私约束
- 绝不在代码、日志或 CLI 输出中打印或硬编码用户的完整车牌、卡号、姓名、证件号或完整设备 UUID（仅展示尾号）。
- 仅面向合法持有的闲置设备进行技术学习与桌面复用，严禁任何非法改造 ETC 或逃避通行收费的行为。
