# MacInfo

**English** | [Русский](README.ru.md)

![macOS](https://img.shields.io/badge/macOS-15.6%2B-blue)
![Architecture](https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)
[![Build Status](https://github.com/iTGower/MacInfo/actions/workflows/build.yml/badge.svg)](https://github.com/iTGower/MacInfo/actions/workflows/build.yml)
![Downloads](https://img.shields.io/github/downloads/ITGower/MacInfo/total?style=flat&label=Downloads)

**Your Mac. At a glance. All data stays on your Mac.**
A comprehensive native macOS system telemetry, hardware monitoring, cooling control, local AI diagnostics, and maintenance suite featuring a modern translucent glass interface and customizable menu bar widgets.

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

## Local AI Assistant (Colibri)

MacInfo integrates an **autonomous local AI engine powered by Colibri** that runs 100% offline on your Mac with zero cloud dependencies, accounts, or telemetry leaving your device. The inference engine and portable Python runtimes (`arm64` and `x86_64`) are bundled inside the app—no Homebrew or system Python installation is required.

### Built-in AI Capabilities
* **Monitor — AI Load Diagnostics:** Evaluates real-time CPU/GPU load, thermal sensors, memory pressure, fan speed, and active processes.
* **Security — AI Report Audit:** Reviews Gatekeeper, SIP, quarantined downloads, and launch agents with actionable recommendations.
* **Cleaner — AI Tips:** Analyzes scanned cache, log, and temporary file categories before deletion to highlight what is safe to remove.
* **Screenshot Editor — AI: Translate & Explain:** Combines Apple Vision OCR with local AI to translate captured text or explain error logs and code snippets.
* **Video Editor — AI Translate SRT:** Transcribes and translates `.srt` subtitles while preserving original timestamps, saving a ready-to-use `*.AI.srt` file.
* **Privacy & Security — AI Signing & Notarization Assistant:** Audits `codesign` / `notarytool` settings and explains build or notarization error logs.

### Setup & Model Selection
1. Open **MacInfo Settings (`Cmd + ,`)** and select **Intelligence** in the left sidebar.
2. Choose and download a model suited to your Mac's RAM capacity (stored locally in `~/colibri-models`):
   * **8–16 GB RAM (MacBook Air, base MacBook Pro, Mac mini):** `Ternary-Bonsai 4B (Fast)` (~1.2 GB) or `Ternary-Bonsai 9B (Balanced)` (~2.6 GB, recommended).
   * **16–24 GB RAM:** `Ternary-Bonsai 27B` (~7.8 GB) or `Qwen 3.8 27B (Compact IQ2)` (~8.6 GB).
   * **24–32+ GB RAM (MacBook Pro M1–M4 Pro / Max):** `Qwen 4 35B-A3B (MoE IQ3)`, `Qwen 3 Coder 30B-A3B`, `Qwen 3.8 27B (Full Q4)`, `Qwen 3.6 35B-A3B (Full)`, or `Qwen 4 35B-A3B (Full Q4)`.
   * **64–128+ GB RAM (Mac Studio / Mac Pro):** `GLM 5.3 (Pro)` (~38 GB) or `DeepSeek V4 Flash` (~58 GB).
3. The engine starts automatically when you use any AI feature and unloads from RAM after **5 minutes** of inactivity. Responses automatically match the interface language (**English, Russian, German, Spanish, or Simplified Chinese**).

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

## Network, Bluetooth & USB

Monitor real-time network throughput, gateway & `1.1.1.1` Ping/Jitter diagnostics, one-click DNS presets, `CoreWLAN` Wi-Fi specs, `iPhone`/`iPad USB` connections, Bluetooth controller & paired device details, and live USB host controllers, buses, ACPI port mapping, and hotplug devices.

<table>
  <tr>
    <td width="33.3%"><img src="screenshots/network.png" alt="Network Diagnostics & Interfaces"></td>
    <td width="33.3%"><img src="screenshots/bluetooth.png" alt="Bluetooth Controller & Devices"></td>
    <td width="33.3%"><img src="screenshots/usb.png" alt="USB Controllers & Devices"></td>
  </tr>
</table>

---

## Built-in Screenshot & Video Editors

Capture, annotate, redact sensitive faces/names, apply `PatchMatch` object removal, straighten perspective, add a custom `MacInfo` watermark, or trim, convert, and AI-translate `.srt` subtitles in built-in native editors.

<table>
  <tr>
    <td width="50%"><img src="screenshots/photo.png" alt="Built-in Screenshot Editor & Watermark"></td>
    <td width="50%"><img src="screenshots/video.png" alt="Built-in Video Editor & AI Subtitles"></td>
  </tr>
</table>

---

## App Uninstaller, Settings & About

Completely uninstall applications together with their leftover caches and preferences, configure polling intervals, menu bar indicators, hotkeys, signing tools, and local AI models in a clean sidebar-driven Settings window, and check for GitHub updates.

<table>
  <tr>
    <td width="50%"><img src="screenshots/apps.png" alt="App Uninstaller"></td>
    <td width="50%"><img src="screenshots/settings.gif" alt="Settings & Menu Bar Customization"></td>
  </tr>
</table>

<p align="center">
  <img src="screenshots/about.png" alt="About MacInfo" width="440">
</p>

---

## System Requirements

* **OS:** macOS 15.6 (Sequoia) or later
* **Architecture:** Apple Silicon (M1 / M2 / M3 / M4 and newer) or Intel processors (including OpenCore Hackintosh)

### Pro Screenshot Editor Workspace & Content-Aware Tools (v4.6.0)
- **Compositor-Style Workspace:** Vertical left Tool Rail, contextual top tool bar, bottom status/zoom bar, 3-tab right inspector (`AI`, `Backdrop`, `Adjustments`), and global `Undo` (`Cmd+Z`) across crops, background removal, transforms, and layers.
- **Content-Aware Spot Healing (Multi-scale PatchMatch):** Erase objects, wires, or clutter using a freehand brush (with adjustable size), circle, or rectangle with texture synthesis and layer caching.
- **Perspective Crop & Histogram Auto Levels:** Drag 4 corner handles to straighten angled documents or screens, and balance exposure, contrast, and white balance in one click.

### Screenshot Editor AI Agent (v4.6.0)
- **Natural-Language Task Planner:** Execute multi-step workflows in plain language across all 5 supported UI languages (`EN`, `RU`, `DE`, `ES`, `ZH-Hans`), e.g. *"hide faces and names, auto-crop window, and translate text"*.
- **Smart Privacy Redaction:** Automatic multi-scale face detection with soft circular radial blur, AI-powered contact name & password/token redaction, and deep 4×4 re-scan mode.
- **One-Click Vision Tools & Manual Stamp:** Instant background removal, smart window auto-crop, and a one-click/drag manual blur tool with rectangle or circle shape toggles.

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

### Native Colibri AI Chat Window (v4.6.0)
- **Built-in macOS Chat Window:** Dedicated native chat interface accessible directly from the menu bar popover with instant model switching (`4B` / `9B` / `27B`) and live engine status.
- **Live Mac Telemetry Context:** One-click toggle to attach real-time CPU, GPU, temperature, RAM, fan, and active app metrics to your questions, plus quick diagnostic prompt chips.
- **Full 5-Language Localization:** Complete localization of UI, quick prompts, and model labels across `EN`, `RU`, `DE`, `ES`, and `ZH-Hans`.
