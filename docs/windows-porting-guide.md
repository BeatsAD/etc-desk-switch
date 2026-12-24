# Windows 10 / 11 适配指南

因为作者主力机是 macOS，所以首版优先实现了原生 SwiftUI/AppKit 成品。好消息是：**Windows 底层对 BLE 广播与锁屏 API 的支持非常友好，甚至有几处比 macOS 更省心**（例如直接暴露真实 BLE MAC 地址、官方公开锁屏 API）。

本文档整理了完整的 macOS → Windows 10/11 能力映射、避坑要点以及两条落地路线。

> 可直接参考的 Python 轻量原型见 [`../platforms/windows/etc_desk_switch_win.py`](../platforms/windows/etc_desk_switch_win.py)（标注为参考实现，欢迎 Windows 开发者提交实测反馈或 PR）。

---

## 一、能力映射表

| 功能模块 | macOS 当前实现 | Windows 10/11 推荐实现 | 关键差异与避坑点 |
| :--- | :--- | :--- | :--- |
| **BLE 广播监听** | `CoreBluetooth` (`CBCentralManager`) | • **Python**：`bleak`（底层 WinRT）<br>• **C#/.NET**：`BluetoothLEAdvertisementWatcher` | **优势**：直接返回真实 BLE MAC 地址（不随机映射到每台电脑独立的 UUID）；<br>**避坑**：必须使用 **`Active` 主动扫描**，否则可能漏掉 Scan Response 里的 `GV_BT_WX` 名称 |
| **只读协议读取** | `ETCInspector.swift` (`CoreBluetooth`) | `bleak.BleakClient` 或 WinRT `BluetoothLEDevice` 连接 `FEE7`，订阅 `FEC8`、分片写 `FEC7` | **协议字节 100% 通用**：AirSync 握手、`33`/`50` 帧封装与只读 APDU 无需改动 |
| **立即锁屏** | `SACLockScreenImmediate`（私有框架） | `user32.LockWorkStation()` | 微软官方公开 API，1 行代码、零权限、毫秒级 |
| **仅息屏** | `pmset displaysleepnow` | `SendMessageW(0xFFFF, 0x0112, 0xF170, 2)` | 即 `WM_SYSCOMMAND` + `SC_MONITORPOWER` |
| **毫秒级静音/恢复** | `CoreAudio` (`kAudioDevicePropertyMute`) | **WASAPI**：Python `pycaw` / C# `NAudio` | 同样 1ms 级响应，可提前记录静音状态与音量值用于恢复现场 |
| **隐藏应用/置顶工作软件** | `NSWorkspace.runningApplications` | `EnumWindows` + `GetWindowThreadProcessId` + `psutil` | **避坑**：慎用 `SW_HIDE`（程序异常退出时窗口会从任务栏“失踪”）；优先用 **`SW_MINIMIZE` 最小化**，并保留“恢复全部窗口”兜底 |
| **Markdown 打卡** | `NoteStore.swift` | 标准 UTF-8 文件追加 | 与 macOS / Obsidian **100% 通用** |
| **漏卡提醒通知** | `UNUserNotificationCenter` | WinRT Toast（`windows-toasts` / `winotify`）+ Webhook | 零协议差异 |
| **托盘常驻与自启** | `NSStatusItem` | • Python：`pystray` + PyInstaller 打包 `.exe`<br>• C#：WPF / WinUI 3 `NotifyIcon` + `HKCU\...\Run` 注册表自启 | — |

---

## 二、核心技术细节与避坑

### 1. 必须启用 `Active` 扫描模式

很多 ETC 广播包会把 `GV_BT_WX` 名称放在 **Scan Response** 帧里。如果只开被动扫描（Passive），可能只能看到未知设备地址而拿不到名称。

- **Python (`bleak`)**：
  ```python
  scanner = BleakScanner(detection_callback=on_detect, scanning_mode="active")
  ```
- **C# (WinRT)**：
  ```csharp
  var watcher = new BluetoothLEAdvertisementWatcher {
      ScanningMode = BluetoothLEScanningMode.Active
  };
  ```

### 2. 休眠/唤醒后重启扫描器

Windows 睡眠或合盖唤醒后，蓝牙监听可能进入挂起或收不到回调状态。建议在原生 GUI 中监听窗口消息 `WM_POWERBROADCAST`（`wParam == PBT_APMRESUMEAUTOMATIC`），延迟 0.5–1 秒后停止并重新启动 `BluetoothLEAdvertisementWatcher`。

### 3. 硬件前提

- **台式机无内置蓝牙**：插一个十几元的 **USB 蓝牙 4.0 / 5.x 适配器**（支持 BLE）即可；
- **系统版本**：Windows 10（1803+）或 Windows 11。

---

## 三、两条推荐实现路线

### 路线 A：Python 轻量原型（3 分钟跑通）
适合快速验证和自定义自动化逻辑，已在本仓库 [`platforms/windows/`](../platforms/windows/) 提供参考脚本，支持：
- 基线对照扫描发现 `GV_BT_WX` / `FEE7` 并打印 MAC 地址；
- 绑定指定 MAC + RSSI 门槛 + 冷却去抖；
- 双击自动锁屏 / WASAPI 静音 / 最小化指定进程窗口 / 追加 Markdown 打卡记录。

后续可用 `pyinstaller --noconsole --onefile` 打包成单文件 `.exe`。

### 路线 B：C# / .NET 原生托盘客户端（推荐社区共建）
如果希望做出和 macOS 版一样精致的桌面体验，建议采用：
- **UI 框架**：WPF（兼容 Win10/11、体积小、系统托盘成熟）或 WinUI 3；
- **BLE 层**：`Microsoft.Windows.SDK.NET.Ref` 调用原生 WinRT `BluetoothLEAdvertisementWatcher`；
- **音频层**：`NAudio` 调用 `MMDeviceEnumerator` / `AudioEndpointVolume.Mute`；
- **配置互通**：沿用与 macOS 版一致的 `config.json` Schema，甚至可以共享同一个 Obsidian/Markdown 打卡目录。

欢迎提交 PR 到 `platforms/windows/`！
