# ETC 桌面开关 (ETC Desk Switch)

**把车上拆下来报废的闲置 ETC，0 硬件成本改造成原生 macOS 桌面物理快捷键与无感打卡器。**

[![Platform](https://img.shields.io/badge/platform-macOS%2013%2B%20%7C%20Windows%2010%2F11%20(guide)-0A84FF?style=flat-square)](#跨平台支持)
[![Site](https://img.shields.io/badge/guide%20site-GitHub%20Pages%20%2B%20Mirrors-30D158?style=flat-square)](https://beatsad.github.io/etc-desk-switch/)
[![Stack](https://img.shields.io/badge/macOS-SwiftUI%20%7C%20CoreBluetooth%20%7C%20CoreAudio-2EA043?style=flat-square)](#二原生-macos-成品etc-桌面开关)
[![License](https://img.shields.io/badge/license-MIT-6E7681?style=flat-square)](LICENSE)

[在线改造指南网站（支持镜像源切换）](https://beatsad.github.io/etc-desk-switch/) · [简体中文](README.md) · [English](README_EN.md)

> [!CAUTION]
> **合规与法律免责声明（请务必阅读）**
>
> **严禁任何形式的非法改造 ETC、篡改 OBU/卡片数据、干扰或逃避高速公路通行收费等违法违规行为。**
>
> 本仓库全部文档、源码与工具**仅用于个人合法持有的闲置/报废设备之硬件复用与技术学习交流**。
> - 所有蓝牙读取工具均**严格限定为纯只读查询**，不包含任何写卡、写 OBU、激活、圈存、参数修改或刷机代码。
> - 本项目主流程不修改、不破解、不重刷原厂固件，仅利用设备自身正常唤醒时的低功耗蓝牙（BLE）广播触发电脑端本地动作。
> - 使用本仓库内容所产生的一切法律、财产与安全责任由使用者自行承担。

<p align="center">
  <img src="assets/hero-banner.png" alt="ETC 桌面开关横版封面" width="100%" />
</p>

---

## 项目亮点

- **0 硬件成本 · 免拆免焊免刷机**：放弃“破解封闭固件”，转为让电脑在后台静默旁听设备正常唤醒时发出的 BLE 广播，结合信号强度（RSSI）门槛与冷却去抖，一块闲置 ETC 直接变成超长续航的无线物理开关。
- **独立蓝牙探测与只读解析工具**：内置 [`ETCInspector`](tools/etc-ble-inspector/)，支持 10 秒环境基线对照扫描、全量 GATT 服务发现，以及纯只读的设备/卡片信息脱敏解析。
- **原生 macOS 菜单栏成品**：纯 SwiftUI + AppKit + CoreBluetooth + CoreAudio 零第三方依赖打造，支持多套快捷键方案、1ms 级原生静音、本机应用隐藏/置顶、Markdown 无感打卡、漏卡提醒与统一 `--json` CLI。
- **Windows 10/11 适配指南与参考原型**：提供完整的 WinRT / Win32 / WASAPI 能力映射指南及轻量 Python 监听触发原型（待 Windows 真机进一步验证，欢迎 PR）。

---

## 跨平台支持

| 平台 | 当前状态 | 入口 |
| :--- | :--- | :--- |
| **macOS 13+** | 完整原生 GUI 成品 + 独立只读探测工具 + CLI | [`app/ETCDeskSwitch/`](app/ETCDeskSwitch/) · [`tools/etc-ble-inspector/`](tools/etc-ble-inspector/) |
| **Windows 10/11** | 完整适配方案文档 + Python 轻量参考原型（待真机复测，欢迎 PR） | [`docs/windows-porting-guide.md`](docs/windows-porting-guide.md) · [`platforms/windows/`](platforms/windows/) |

---

## 一、如何获取 ETC 蓝牙状态与读取内部信息

很多同学手里的闲置 ETC 插上 Type-C 发现没有串口，单按侧键蓝灯闪一下就灭，在系统蓝牙里也搜不到。本项目先通过独立工具 [`tools/etc-ble-inspector/`](tools/etc-ble-inspector/) 完整跑通了“摸底破案”。

### 1. 两个关键的硬件唤醒暗号（以第三代隐藏式 / `OBU6518` 方案为例）

1. **背面防拆按压开关必须保持压紧**：正常贴装时外壳顶柱会压住防拆键；裸板弹起状态下，很多固件会限制蓝牙开启。
2. **1 秒内快速双击侧键 2 下**：单按通常只用于电量提示，不会开启蓝牙广播；快速双击后听到“滴”一声、蓝灯亮起，设备才会发出约 **30 秒**的 `GV_BT_WX`（服务 `FEE7`）低功耗蓝牙广播，随后自动深度休眠。

<p align="center">
  <img src="assets/hardware-teardown.jpg" alt="OBU6518 主板正反面硬件结构标注" width="92%" />
  <br />
  <sub>实拍主板正反面结构参考：标注了 Type-C 接口、疑似蓝牙芯片（YC1021）、疑似蜂鸣器、外壳侧键、中央防拆检测开关与内置电池位置（芯片型号以具体批次实物为准）。</sub>
</p>

### 2. 独立工具 `ETCInspector` 的只读探测流程

```mermaid
flowchart LR
    A["10s 环境基线扫描"] --> B["压紧防拆键 + 双击侧键"]
    B --> C["50s 唤醒差分筛选<br/>(标记 ETC 线索 / 新增)"]
    C --> D["手动确认并连接目标"]
    D --> E["全量 GATT 发现<br/>(1800 / 180A / 180F)"]
    E --> F["FEE7 / AirSync 握手<br/>(仅发送纯只读 APDU)"]
    F --> G["默认脱敏展示与日志导出"]
```

- **不盲连陌生设备**：仅在用户确认目标后连接，遇到系统配对弹窗直接取消。
- **默认日志脱敏**：合同序列号、卡号、车牌号等字段默认中间遮蔽显示，导出日志保存到 `~/Documents/ETCInspectorLogs/`。
- 详细帧结构（AirSync `FE01`、金溢 `33` 帧、新国标 `50` 帧与只读 APDU 表）见 [`docs/ble-protocol-notes.md`](docs/ble-protocol-notes.md)。

快速编译并运行探测工具（macOS）：

```bash
cd tools/etc-ble-inspector
bash build.sh
open "build/ETC 连通与信息读取.app"
```

---

## 二、原生 macOS 成品：《ETC 桌面开关》

在确认设备每次双击都能稳定广播 `GV_BT_WX` 后，我们用纯原生 SwiftUI + AppKit + CoreBluetooth + CoreAudio 写成了日常可贴在桌底或摆在桌边的菜单栏工具。

<table align="center" width="100%">
  <tr>
    <td align="center" width="50%">
      <img src="assets/ui-popover-dark.png" alt="ETC 桌面开关暗色菜单栏面板" height="360" /><br />
      <sub><strong>菜单栏主面板</strong>（3 模式铺满 · 融合控制卡片）</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/ui-settings-shortcut.png" alt="快捷键多方案设置页" height="360" /><br />
      <sub><strong>快捷键多方案设置</strong>（锁屏 · 静音 · 隐藏应用）</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="assets/ui-settings-note.png" alt="打卡模板与规则配置页" height="360" /><br />
      <sub><strong>Markdown 打卡与模板设置</strong>（自定义行格式）</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/ui-settings-reminder.png" alt="打卡规则与漏卡提醒设置页" height="360" /><br />
      <sub><strong>打卡规则与漏卡提醒</strong>（系统通知 · Webhook）</sub>
    </td>
  </tr>
</table>

### 核心功能

1. **物理快捷键（支持多方案切换）**
   - 预置 `仅锁屏` / `静音隐藏` / `办公切换`，可自由新增、重命名、组合动作；
   - 支持**立即锁屏**、**仅息屏**、**CoreAudio 1ms 级原生静音与恢复现场**；
   - 自动扫描本机已安装应用（含真实图标），自由勾选需要**隐藏的应用名单**与**置顶的工作应用**；
   - 支持串联 **macOS 快捷指令 (Shortcuts)** 与自定义 **Shell 命令**。
2. **无感 Markdown 打卡 + 定时漏卡提醒**
   - 双击自动往本地日记或 **Obsidian 笔记**追加自定义模板的时间戳记录；
   - 内置 Markdown 记录编辑器，支持随时补卡、撤销与手动修改；
   - 可按工作日/每日设置时间窗，超时未收到信号自动弹出系统通知或推送 Webhook。
3. **三模式智能路由：`快捷键 | 智能 | 打卡`**
   - **`快捷键`**：无论何时双击，一律执行当前快捷键方案；
   - **`打卡`**：无论何时双击，一律追加打卡记录；
   - **`智能`**：落在打卡时间窗内双击自动记卡，时间窗外双击秒变物理快捷键。
4. **开发者与 AI Agent 友好（CLI JSON 契约）**
   - 零第三方依赖，支持 `make build` / `make test` / `make preview` / `make doctor`；
   - 所有子命令传入 `--json` 均返回统一信封 `{ ok, command, data, durationMs }`，修改类命令通过分布式通知让运行中的 GUI 实时热重载。

### macOS 一键编译与运行

环境要求：macOS 13+、Xcode Command Line Tools（`xcode-select --install`）。

```bash
cd app/ETCDeskSwitch
make build     # 零依赖 swiftc 编译 + ad-hoc 签名到 build/ETC 桌面开关.app
make test      # 运行离线协议/UI 自测与全部 CLI JSON 契约测试
make run       # 启动菜单栏应用
```

> 首次打开若 macOS 提示来自未识别开发者，请在「系统设置 → 隐私与安全性」中允许打开，并在蓝牙授权弹窗中点击「允许」。

---

## 三、基于读到的蓝牙与内部信息，还能开发哪些好玩的功能？

除了本仓库已经落地的快捷键与打卡器，我们整理了 **3 个层次共 11 个延伸创意**（完整思路见 [`docs/creative-ideas.md`](docs/creative-ideas.md)）：

- **第一层｜零改板，仅监听广播唤醒 + RSSI**
  - 物理“双因素”确认键（部署/清理脚本前必须双击确认）
  - Home Assistant / 智能家居无线开关（开关台灯、会议红灯、离家模式）
  - 番茄钟与专注模式实体按钮
- **第二层｜连接读取内部状态（防拆字节、电量、公开信息）**
  - 收纳盒/设备底座简易“被挪动”提示（基于防拆按压状态变化）
  - 复古极客桌面状态卡 / 墨水屏仪表盘
  - 多台闲置 ETC 分区域绑定不同场景
- **第三层｜20 元级“借壳换芯”完全体**
  - 保留外壳、按键和太阳能板，换入 **ESP32-C3 SuperMini** 或 **Seeed XIAO nRF52840 (Sense)**，直接变成标准蓝牙键盘（BLE HID），解锁单击/双击/长按、自定义声光与真·陀螺仪移动检测。

---

## 文档索引

| 文档 | 内容 |
| :--- | :--- |
| [`docs/ble-protocol-notes.md`](docs/ble-protocol-notes.md) | BLE 广播线索、AirSync (`FE01`) 握手、金溢 `33` / 新国标 `50` 帧与只读 APDU 笔记 |
| [`docs/windows-porting-guide.md`](docs/windows-porting-guide.md) | Windows 10/11 完整适配方案（WinRT 蓝牙、Win32 锁屏、WASAPI 静音、安全隐藏窗口与避坑） |
| [`docs/creative-ideas.md`](docs/creative-ideas.md) | 基于读取状态可延伸开发的 11 个趣味项目脑洞 |
| [`docs/hardware-mod-guide.md`](docs/hardware-mod-guide.md) | 蜂鸣器物理静音方法（含防短路提醒）与 ESP32-C3 / XIAO 借壳换芯清单 |
| [`docs/site-mirror-deploy.md`](docs/site-mirror-deploy.md) | 纯静态改造指南网站 `site/` 与国内高速镜像部署说明（GitHub Pages / EdgeOne / Cloudflare） |
| [`app/ETCDeskSwitch/AGENTS.md`](app/ETCDeskSwitch/AGENTS.md) | macOS 主应用模块化结构、CLI 契约与无障碍标识符 |

---

## 常见 FAQ

**Q：双击时 ETC 发出的“滴”声太吵，能用软件关掉吗？**
不能。这声“滴”是原板封闭固件写死驱动板上蜂鸣器发出的，没有静音指令。想安静使用可以用泡棉胶/电工胶带堵住蜂鸣器发声孔（可降噪约 70%–90%），或注意绝缘防短路后断开蜂鸣器引脚。Mac 端打卡提示音则可以在设置里直接关闭。

**Q：为什么一定要双击，按一下不行吗？**
第三代隐藏式 ETC 的固件通常设计为“单按查电量，1 秒内双击开蓝牙广播”。如果想自定义单击/双击/长按并去掉冷却时间，可以参考 [`docs/hardware-mod-guide.md`](docs/hardware-mod-guide.md) 中的借壳换芯路线。

**Q：Windows 用户能用吗？**
可以。请先查看 [`docs/windows-porting-guide.md`](docs/windows-porting-guide.md)，并试用 [`platforms/windows/etc_desk_switch_win.py`](platforms/windows/etc_desk_switch_win.py) 轻量参考脚本。欢迎 Windows 开发者提交实测反馈或 PR（如原生 WPF / WinUI 3 客户端）。

---

## 参与贡献

欢迎提交 Issue 与 Pull Request，尤其是：
- Windows 10/11 真机实测报告与系统托盘 GUI 实现；
- 更多合法闲置 ETC 型号的只读广播唤醒规律记录（提交日志前请务必脱敏）；
- Linux（BlueZ）监听端适配；
- 有趣的快捷指令、Home Assistant 联动模板或借壳换芯外壳 3D 模型。

## License

[MIT License](LICENSE) · 再次提醒：**严禁非法改造 ETC 或逃避收费，本仓库仅用于技术学习与交流。**
