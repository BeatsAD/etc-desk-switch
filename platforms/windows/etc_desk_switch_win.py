#!/usr/bin/env python3
"""Windows 10/11 reference listener for retired ETC BLE advertisements.

Status:
    Reference implementation based on WinRT (bleak), Win32 (user32), and WASAPI
    (pycaw). Not yet tested on physical Windows hardware in this repo — PRs and
    issue reports are very welcome!

Compliance Notice:
    Illegal modification of ETC devices, tampering with OBU/card data, or toll
    evasion is strictly prohibited. This script is strictly for technical
    learning and personal reuse of legally owned idle hardware.
"""

from __future__ import annotations

import argparse
import asyncio
import ctypes
from datetime import datetime
from pathlib import Path
import sys
import time
from typing import Dict, List, Optional, Set

# Optional Windows-only dependencies are imported lazily so `--help` and
# `py_compile` work cross-platform.
KNOWN_NAME_HINTS = ("GV_BT_WX", "GENVICT", "WANJI", "ETC", "OBU")
KNOWN_SERVICE_UUIDS = ("0000fee7-0000-1000-8000-00805f9b34fb",)


def is_windows() -> bool:
    return sys.platform == "win32"


def is_etc_candidate(name: str, service_uuids: List[str]) -> bool:
    upper_name = (name or "").upper()
    if any(hint in upper_name for hint in KNOWN_NAME_HINTS):
        return True
    lower_services = {u.lower() for u in service_uuids}
    return any(s in lower_services for s in KNOWN_SERVICE_UUIDS)


def append_markdown_checkin(note_path: Path, rule_name: str, rssi: int, note: str) -> None:
    note_path.parent.mkdir(parents=True, exist_ok=True)
    now = datetime.now()
    line = f"- [x] {now:%H:%M:%S}｜{rule_name}｜{note} (RSSI {rssi} dBm)\n"
    if not note_path.exists():
        header = f"# {now:%Y-%m-%d} ETC 打卡记录\n\n## 打卡记录\n\n"
        note_path.write_text(header + line, encoding="utf-8")
    else:
        with note_path.open("a", encoding="utf-8") as fh:
            fh.write(line)
    print(f"[打卡] 已追加到 {note_path}: {line.strip()}")


def lock_windows_workstation(dry_run: bool) -> None:
    if dry_run or not is_windows():
        print("[动作] 模拟锁屏 (user32.LockWorkStation)")
        return
    ctypes.windll.user32.LockWorkStation()
    print("[动作] 已锁屏")


def mute_windows_audio(dry_run: bool) -> None:
    if dry_run or not is_windows():
        print("[动作] 模拟 WASAPI 毫秒级静音")
        return
    from ctypes import POINTER, cast
    from comtypes import CLSCTX_ALL
    from pycaw.pycaw import AudioUtilities, IAudioEndpointVolume

    devices = AudioUtilities.GetSpeakers()
    interface = devices.Activate(IAudioEndpointVolume._iid_, CLSCTX_ALL, None)
    volume = cast(interface, POINTER(IAudioEndpointVolume))
    volume.SetMute(1, None)
    print("[动作] 已静音 (WASAPI)")


def minimize_processes(process_names: List[str], dry_run: bool) -> None:
    if not process_names:
        return
    targets = {p.lower() for p in process_names}
    if dry_run or not is_windows():
        print(f"[动作] 模拟最小化窗口: {', '.join(sorted(targets))}")
        return

    import psutil

    user32 = ctypes.windll.user32
    SW_MINIMIZE = 6
    minimized = 0

    @ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_void_p)
    def enum_cb(hwnd: int, _lparam: int) -> bool:
        nonlocal minimized
        if not user32.IsWindowVisible(hwnd):
            return True
        pid = ctypes.c_ulong(0)
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        try:
            pname = psutil.Process(pid.value).name().lower()
        except Exception:
            return True
        if pname in targets:
            user32.ShowWindow(hwnd, SW_MINIMIZE)
            minimized += 1
        return True

    user32.EnumWindows(enum_cb, 0)
    print(f"[动作] 已最小化 {minimized} 个目标窗口")


async def run_baseline_scan(baseline_sec: int, wake_sec: int) -> None:
    from bleak import BleakScanner

    baseline: Set[str] = set()
    wake_seen: Dict[str, str] = {}
    phase = "baseline"

    def on_detect(device, adv) -> None:
        addr = device.address.upper()
        name = adv.local_name or device.name or "(无名称)"
        svcs = list(adv.service_uuids or [])
        rssi = adv.rssi
        is_hit = is_etc_candidate(name, svcs)
        if phase == "baseline":
            baseline.add(addr)
            if is_hit:
                print(f"[基线线索] {name} [{addr}] RSSI={rssi} dBm 服务={','.join(svcs)}")
        else:
            if addr not in baseline and addr not in wake_seen:
                tag = "ETC线索·新增" if is_hit else "唤醒新增"
                wake_seen[addr] = name
                print(f"[{tag}] {name} [{addr}] RSSI={rssi} dBm 服务={','.join(svcs)}")

    # Active mode is required so Scan Response names like GV_BT_WX are captured.
    scanner = BleakScanner(detection_callback=on_detect, scanning_mode="active")
    print(f"开始基线扫描 ({baseline_sec}s)，请先保持 ETC 静止...")
    await scanner.start()
    await asyncio.sleep(baseline_sec)
    phase = "wake"
    print(f"基线完成（记录 {len(baseline)} 个设备）。请压紧防拆开关并在 1 秒内双击侧键 ({wake_sec}s)...")
    await asyncio.sleep(wake_sec)
    await scanner.stop()
    print(f"扫描结束，唤醒阶段新增 {len(wake_seen)} 个设备。")


async def run_listener(args: argparse.Namespace) -> None:
    from bleak import BleakScanner

    bound_mac = args.bind.upper()
    last_trigger = 0.0

    def trigger_actions(rssi: int) -> None:
        nonlocal last_trigger
        now = time.monotonic()
        if now - last_trigger < args.cooldown:
            return
        last_trigger = now
        print(f"\n[{datetime.now():%H:%M:%S}] 命中绑定设备 (尾号 {bound_mac[-5:]}) RSSI={rssi} dBm")

        if args.mode in ("shortcut", "both"):
            if args.mute:
                mute_windows_audio(args.dry_run)
            if args.hide:
                minimize_processes(args.hide, args.dry_run)
            if args.lock:
                lock_windows_workstation(args.dry_run)

        if args.mode in ("checkin", "both"):
            note_path = Path(args.note).expanduser()
            append_markdown_checkin(note_path, args.rule_name, rssi, args.note_text)

    def on_detect(device, adv) -> None:
        addr = device.address.upper()
        if addr != bound_mac:
            return
        if adv.rssi < args.rssi:
            return
        trigger_actions(adv.rssi)

    scanner = BleakScanner(detection_callback=on_detect, scanning_mode="active")
    print(
        f"正在监听设备尾号 {bound_mac[-5:]} | 模式={args.mode} | "
        f"RSSI门槛={args.rssi} dBm | 冷却={args.cooldown}s | 按 Ctrl+C 退出"
    )
    await scanner.start()
    try:
        while True:
            await asyncio.sleep(1.0)
    except (KeyboardInterrupt, asyncio.CancelledError):
        pass
    finally:
        await scanner.stop()
        print("已停止监听。")


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="ETC Desk Switch — Windows 10/11 BLE 监听参考实现（仅用于合法闲置设备技术交流）"
    )
    p.add_argument("--scan", action="store_true", help="运行基线对照扫描，查找 ETC 的 BLE MAC 地址")
    p.add_argument("--baseline-sec", type=int, default=10, help="基线扫描秒数（默认 10）")
    p.add_argument("--wake-sec", type=int, default=50, help="唤醒扫描秒数（默认 50）")
    p.add_argument("--bind", type=str, default="", help="绑定目标设备的 BLE MAC 地址（如 AA:BB:CC:DD:EE:FF）")
    p.add_argument("--mode", choices=("shortcut", "checkin", "both"), default="shortcut", help="触发模式")
    p.add_argument("--rssi", type=int, default=-85, help="触发信号强度门槛 dBm（默认 -85）")
    p.add_argument("--cooldown", type=int, default=40, help="冷却去抖秒数（默认 40）")
    p.add_argument("--lock", action="store_true", help="触发立即锁屏")
    p.add_argument("--mute", action="store_true", help="触发 WASAPI 毫秒级静音")
    p.add_argument("--hide", nargs="*", default=[], help="要最小化的进程名列表（如 WeChat.exe msedge.exe）")
    p.add_argument("--note", type=str, default="~/Documents/ETCDeskSwitch/checkin.md", help="Markdown 打卡文件路径")
    p.add_argument("--rule-name", type=str, default="桌面打卡", help="打卡条目标题")
    p.add_argument("--note-text", type=str, default="ETC开关", help="打卡备注文本")
    p.add_argument("--dry-run", action="store_true", help="仅打印动作，不实际锁屏或静音")
    return p


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()

    if args.scan:
        asyncio.run(run_baseline_scan(args.baseline_sec, args.wake_sec))
        return 0

    if not args.bind:
        parser.print_help()
        print("\n提示：先运行 `python etc_desk_switch_win.py --scan` 获取闲置 ETC 的 BLE MAC 地址。")
        return 2

    asyncio.run(run_listener(args))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
