# ETC Desk Switch

**Turn a retired car ETC (Electronic Toll Collection) OBU into a zero-cost physical desktop shortcut button & passive Markdown check-in trigger for macOS — no soldering, no reflashing.**

[![Platform](https://img.shields.io/badge/platform-macOS%2013%2B%20%7C%20Windows%2010%2F11%20(guide)-0A84FF?style=flat-square)](#platform-support)
[![Site](https://img.shields.io/badge/guide%20site-GitHub%20Pages%20%2B%20Mirrors-30D158?style=flat-square)](https://beatsad.github.io/etc-desk-switch/)
[![Stack](https://img.shields.io/badge/macOS-SwiftUI%20%7C%20CoreBluetooth%20%7C%20CoreAudio-2EA043?style=flat-square)](#macos-app-etc-desk-switch)
[![License](https://img.shields.io/badge/license-MIT-6E7681?style=flat-square)](LICENSE)

[Interactive Guide Site (with Mirrors)](https://beatsad.github.io/etc-desk-switch/) · [简体中文](README.md) · [English](README_EN.md)

> [!CAUTION]
> **Legal & Compliance Notice**
>
> **Illegal modification of ETC devices, tampering with OBU or card data, interfering with toll systems, or toll evasion is strictly prohibited.**
>
> Everything in this repository (docs, source code, and tools) is provided **strictly for educational purposes, technical exchange, and personal reuse of legally owned idle/retired hardware**.
> - All BLE inspection utilities are **strictly read-only** (no card writes, no activation, no parameter modification, no firmware flashing).
> - The main desktop app never modifies or pairs with the OBU firmware — it simply listens passively to the BLE advertisement broadcast emitted when the button is double-clicked.
> - Users assume full legal and safety responsibility for how they use this project.

<p align="center">
  <img src="assets/hero-banner.png" alt="ETC Desk Switch Widescreen Hero Banner" width="100%" />
</p>

---

## Why This Exists

Once removed from a windshield, a retired third-generation hidden ETC unit becomes useless for highway tolls — yet it still packs a tactile side button, a BLE radio, a lithium battery, and a solar panel.

Instead of spending money on another wireless macro button or tearing down the board to reflash locked firmware, **change the mindset**: stop trying to control the closed device, and simply **listen to its BLE advertisement** on your computer.

## Platform Support

| Platform | Status | Entry |
| :--- | :--- | :--- |
| **macOS 13+** | Full native menu bar app + standalone read-only BLE inspector + JSON CLI | [`app/ETCDeskSwitch/`](app/ETCDeskSwitch/) · [`tools/etc-ble-inspector/`](tools/etc-ble-inspector/) |
| **Windows 10/11** | Complete porting guide + lightweight Python reference prototype (PRs welcome) | [`docs/windows-porting-guide.md`](docs/windows-porting-guide.md) · [`platforms/windows/`](platforms/windows/) |

---

## 1. Standalone BLE Inspector (How to Detect & Read Status)

Many hidden OBUs have a USB-C port for emergency charging only (no serial device) and stay asleep until properly woken up:

1. **Keep the rear tamper switch pressed** (firmware may inhibit BLE when unmounted).
2. **Double-click the side button within 1 second** — the buzzer beeps, the blue LED turns on, and the unit advertises `GV_BT_WX` (service `FEE7`) for ~30 seconds before returning to deep sleep.

<p align="center">
  <img src="assets/hardware-teardown.jpg" alt="OBU6518 PCB teardown diagram" width="92%" />
  <br />
  <sub>PCB layout reference highlighting the USB-C port, suspected BLE chip (YC1021), buzzer, side button, center tamper switch, and internal battery.</sub>
</p>

[`tools/etc-ble-inspector/`](tools/etc-ble-inspector/) provides a standalone macOS app (`ETCInspector.swift`) featuring:
- 10s ambient baseline + 50s wake-up differential BLE scan;
- Full GATT service discovery (`1800`, `180A`, `180F`);
- Read-only AirSync (`FE01`) handshake + Genvict `33` / `50` framing parser with **log masking enabled by default**.

```bash
cd tools/etc-ble-inspector
bash build.sh
open "build/ETC 连通与信息读取.app"
```

## 2. macOS App: ETC Desk Switch

<table align="center" width="100%">
  <tr>
    <td align="center" width="50%">
      <img src="assets/ui-popover-dark.png" alt="Menu bar popover (Dark)" height="360" /><br />
      <sub><strong>Menu Bar Popover</strong> (Full-width 3-mode switch)</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/ui-settings-shortcut.png" alt="Shortcut profiles settings" height="360" /><br />
      <sub><strong>Shortcut Profiles</strong> (Lock · Mute · Hide Apps)</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="assets/ui-settings-note.png" alt="Markdown check-in template settings" height="360" /><br />
      <sub><strong>Markdown Check-In</strong> (Custom template &amp; path)</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/ui-settings-reminder.png" alt="Check-in rules and missed reminders" height="360" /><br />
      <sub><strong>Rules &amp; Reminders</strong> (Notifications · Webhook)</sub>
    </td>
  </tr>
</table>

- **Customizable Shortcut Profiles**: Instant screen lock, display sleep, **~1 ms CoreAudio mute/restore**, hide selected installed apps, activate a work app, run Apple Shortcuts or shell commands.
- **Passive Markdown Check-In & Reminders**: Append customizable timestamped entries to local Markdown / Obsidian notes with missed-rule notifications and optional Webhooks.
- **3-Mode Smart Routing (`Shortcut | Smart | Check-In`)**: In `Smart` mode, presses inside your check-in window log an entry; presses outside trigger your desktop shortcut.
- **Agent-Friendly CLI**: Every command accepts `--json` returning a uniform envelope, with live hot-reload over `DistributedNotificationCenter`.

```bash
cd app/ETCDeskSwitch
make build && make test && make run
```

## 3. Ideas, Windows Porting & Hardware Mods

- **Protocol Notes (Read-Only)**: [`docs/ble-protocol-notes.md`](docs/ble-protocol-notes.md)
- **Windows 10/11 Porting Guide (WinRT / Win32 / WASAPI)**: [`docs/windows-porting-guide.md`](docs/windows-porting-guide.md) & [`platforms/windows/`](platforms/windows/)
- **11 Creative Project Ideas**: [`docs/creative-ideas.md`](docs/creative-ideas.md)
- **Buzzer Silencing & ESP32-C3 / XIAO nRF52840 Shell-Swap Guide**: [`docs/hardware-mod-guide.md`](docs/hardware-mod-guide.md)
- **Static Site & Mirror Hosting Guide**: [`docs/site-mirror-deploy.md`](docs/site-mirror-deploy.md) (`site/`)

## License

[MIT License](LICENSE) — Educational and technical exchange only. Illegal modification of ETC devices or toll evasion is strictly prohibited.
