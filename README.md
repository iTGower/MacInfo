# MacInfo

**English** | [Русский](README.ru.md)

![macOS](https://img.shields.io/badge/macOS-15.6%2B-blue)
![Architecture](https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)
[![Build Status](https://github.com/iTGower/MacInfo/actions/workflows/build.yml/badge.svg)](https://github.com/iTGower/MacInfo/actions/workflows/build.yml)

**Your Mac. At a glance. All data stays on your Mac.**
A comprehensive native macOS system telemetry, hardware monitoring, cooling control, and maintenance suite featuring a modern translucent glass interface and customizable menu bar widgets.

---

## System Overview

Get a complete overview of your Mac hardware & OS: macOS release and build, model identifier, architecture, CPU core count, memory type, GPU with Metal version, serial number toggle, and quick system shortcuts.

<p align="center">
  <img src="screenshots/overview.png" alt="MacInfo Overview" width="820">
</p>

---

## Live Monitoring & Menu Bar Widgets

Track real-time CPU load, RAM breakdown, GPU utilization, SSD throughput, network speed, battery health, and thermal sensors in customizable dashboard cards or pin live indicators directly to your macOS menu bar.

<table>
  <tr>
    <td width="50%"><img src="screenshots/monitoring.png" alt="Live Monitoring Dashboard"></td>
    <td width="50%"><img src="screenshots/menubar.png" alt="Menu Bar Live Telemetry Popover"></td>
  </tr>
</table>

---

## Storage & S.M.A.R.T. Health

Inspect physical drives and mounted volumes with OS detection, live **SSD/NVMe temperature (`°C`)** and **endurance (`%`)** badges, native IOKit / IOHID NAND thermal telemetry, drive speed benchmarks, and EFI partition controls.

<p align="center">
  <img src="screenshots/storage.png" alt="Storage & S.M.A.R.T. Health" width="820">
</p>

---

## Graphics & Displays

Inspect GPU core count, Metal support, real-time GPU load, and detailed parameters for every connected display including native/UI resolution, refresh rate, HDR headroom, and physical size.

<p align="center">
  <img src="screenshots/graphics.png" alt="Graphics & Displays" width="820">
</p>

---

## Audio & Sound Devices

Switch active output and input audio devices, adjust volume and balance, change sample rates, inspect audio codecs, and monitor real-time microphone input levels.

<table>
  <tr>
    <td width="50%"><img src="screenshots/audio-output.png" alt="Audio Output Devices"></td>
    <td width="50%"><img src="screenshots/audio-input.png" alt="Audio Input & Live Mic Meter"></td>
  </tr>
</table>

---

## Network & Bluetooth

Monitor real-time network throughput, gateway & `1.1.1.1` Ping/Jitter diagnostics, one-click DNS presets, human-readable Wi-Fi controller chipsets, and Bluetooth controller & paired device details.

<table>
  <tr>
    <td width="50%"><img src="screenshots/network.png" alt="Network Diagnostics & Interfaces"></td>
    <td width="50%"><img src="screenshots/bluetooth.png" alt="Bluetooth Controller & Devices"></td>
  </tr>
</table>

---

## App Uninstaller, Settings & About

Completely uninstall applications together with their leftover caches and preferences, customize polling intervals and menu bar indicators, and check for GitHub updates.

<table>
  <tr>
    <td width="50%"><img src="screenshots/apps.png" alt="App Uninstaller"></td>
    <td width="50%"><img src="screenshots/settings.png" alt="Settings & Menu Bar Customization"></td>
  </tr>
</table>

<p align="center">
  <img src="screenshots/about.png" alt="About MacInfo" width="440">
</p>

---

## System Requirements

* **OS:** macOS 15.6 (Sequoia) or later
* **Architecture:** Apple Silicon (M1 / M2 / M3 / M4 and newer) or Intel processors (including OpenCore Hackintosh)

## Installation

1. Go to the **[Releases](../../releases)** page and download the appropriate `.dmg` installer:
   * `MacInfo-vX.X.X-arm64.dmg` — for **Apple Silicon** Macs
   * `MacInfo-vX.X.X-x86_64.dmg` — for **Intel-based** Macs
   * `MacInfo-vX.X.X-universal.dmg` — **Universal** build (compatible with all Macs)
2. Open the downloaded `.dmg` file and drag **MacInfo** into your **Applications** folder.

<p align="center">
  <img src="screenshots/dmg-installer.png" alt="MacInfo DMG Installer" width="640">
</p>

### First Launch (Gatekeeper)

```bash
xattr -cr "/Applications/MacInfo.app"
```

### Microphone Input Level Meter on Hackintosh (AMFI Disabled)

```bash
BUNDLE_ID=\$(defaults read "/Applications/MacInfo.app/Contents/Info" CFBundleIdentifier 2>/dev/null || echo "com.opusit.MacInfo")
sqlite3 ~/Library/Application\ Support/com.apple.TCC/TCC.db "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceMicrophone', '\$BUNDLE_ID', 0, 2, 4, 1, 0);"
```

## License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.

## Author

**Made by opusiT** ([@iTGower](https://github.com))
