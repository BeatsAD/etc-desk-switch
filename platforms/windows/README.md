# Windows 10 / 11 参考实现

> **状态说明**：本脚本为根据 WinRT（`bleak`）、Win32（`user32`）和 WASAPI（`pycaw`）编写的**参考实现**，目前仓库作者仅在 macOS 完成了全量真机验证，欢迎 Windows 开发者测试并提交 Feedback / PR。
>
> **合规声明**：严禁非法改造 ETC 或逃避收费，本脚本仅用于合法闲置设备的技术学习与个人桌面复用。

## 3 分钟快速运行

1. 确认系统为 Windows 10（1803+）或 Windows 11，且已开启蓝牙（台式机可插 USB 蓝牙适配器）。
2. 安装 Python 3.10+ 并安装依赖：
   ```powershell
   pip install -r requirements.txt
   ```
3. 运行基线对照扫描，获取你闲置 ETC 的 BLE MAC 地址：
   ```powershell
   python etc_desk_switch_win.py --scan
   ```
   待提示基线完成后，**压紧背面防拆开关并在 1 秒内双击侧键**，找到标记为 `ETC线索·新增` 的设备 MAC。
4. 启动后台监听（以“双击立即锁屏 + 静音”为例，可先加 `--dry-run` 演练）：
   ```powershell
   python etc_desk_switch_win.py --bind AA:BB:CC:DD:EE:FF --lock --mute --hide WeChat.exe
   ```
5. 同时开启 Markdown 打卡记录：
   ```powershell
   python etc_desk_switch_win.py --bind AA:BB:CC:DD:EE:FF --mode both --lock --note "C:\Notes\etc-checkin.md"
   ```

更多原生 C# / WPF / WinUI 3 移植思路与避坑说明，请阅读 [`../../docs/windows-porting-guide.md`](../../docs/windows-porting-guide.md)。
