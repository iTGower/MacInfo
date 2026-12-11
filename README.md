# MacInfo

**English** | [Русский](README.ru.md)

![macOS](https://img.shields.io/badge/macOS-15.6%2B-blue)
![Architecture](https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![License: MIT](https://img.shields.io/badge/License-MIT-green)
[![Build Status](https://github.com/iTGower/MacInfo/actions/workflows/build.yml/badge.svg)](https://github.com/iTGower/MacInfo/actions/workflows/build.yml)

**Your Mac. At a glance. All data stays on your Mac.**

A comprehensive native macOS system telemetry, hardware monitoring, cooling control, and maintenance suite featuring a modern translucent glass interface and customizable menu bar widgets.

---

## Screenshots

| System Dashboard & Menu Bar | Live Monitoring & Widgets |
| :---: | :---: |
| ![Overview](screenshots/overview.png) | ![Monitoring](screenshots/monitoring.png) |

| App Uninstaller | System & Developer Cleanup |
| :---: | :---: |
| ![Apps](screenshots/apps.png) | ![Cleanup](screenshots/cleanup.png) |

| Custom Fan Curve & Presets | Settings & Customization |
| :---: | :---: |
| ![Fan Control](screenshots/fan-control.png) | ![Settings](screenshots/settings.png) |

| macOS Desktop Widgets | About MacInfo |
| :---: | :---: |
| ![Widgets](screenshots/widgets.png) | ![About](screenshots/about.png) |

| Hardware Details (Apple Silicon) | Hardware Details (Intel / OpenCore) |
| :---: | :---: |
| ![Apple Silicon Details](screenshots/features-apple-silicon.png) | ![Intel Details](screenshots/features-intel.png) |

---

### What's New in v2.3.0
- **Interactive Hardware Controls:** Toggle Bluetooth power and connect/disconnect devices, switch DNS presets & flush DNS cache, monitor live Ping/Jitter & reveal Wi-Fi passwords, control Audio Mute/Balance/Sample Rate & Mic Loopback.
- **Storage & Hackintosh Tools:** Scan top-5 largest folders on any volume, detect OpenCore version & open `config.plist` on mounted EFI partitions, and inspect Optical Drives (`CD/DVD/BD`) and `Thunderbolt / USB4` buses.
- **Multi-Format Export & Auto-Updates:** Export reports in `.md`, `.json`, or `.txt` with optional serial/MAC/IP redaction (`⌘⇧E`), and check for new releases directly via GitHub Releases.

## Features

* **All-in-One Hardware Dashboard:** Real-time cards for CPU load & top processes, RAM breakdown (App, Wired, Compressed, Cached, Swap), GPU utilization & temperature, Storage capacity, Battery/AC power, and Network throughput.
* **Deep Hardware Inspection (Audio, Bluetooth, Displays, Network & Storage):** Inspect connected displays (HDR headroom, color depth, VRR, physical size), audio output/input devices & codecs (`AppleALC` / `Layout ID`), Bluetooth controller & paired device battery/RSSI, detailed network interfaces (`Controller`, `Driver`, `Built-in`, `DNS`, masked `IPv6`/`MAC`), and mounted volumes with OS detection (macOS, Windows, Linux), disk eject, and EFI partition mount/unmount controls.
* **Native macOS Desktop Widgets:** Pin Small, Medium, or Large interactive telemetry widgets (CPU, RAM, SSD) directly to your desktop.
* **Customizable Menu Bar Monitor:** Pin live metrics directly to your macOS menu bar — including Network speed, Storage, RAM, GPU, FPS, CPU load & temperature, Fan RPM, and Battery — with adjustable polling intervals (down to 2 seconds).
* **Advanced Cooling & Fan Control:** Switch between **Auto**, **Manual**, and **Custom 4-Point Curve** modes, or apply quick presets (**Silent**, **Balanced**, **Gaming**) while monitoring all thermal sensors.
* **System & Developer Cleanup:** Scan and clean Xcode `DerivedData`, build caches, logs, large files, and downloads.
* **App Uninstaller & Startup Manager:** Completely remove applications along with their associated caches and preferences, manage startup items, and inspect SSD TRIM status.
* **Privacy-First & Multi-Language:** 100% local execution ("All data stays on your Mac"), launch-at-login support, System/Light/Dark themes, and built-in multi-language localization.

## System Requirements

* **OS:** macOS 15.6 (Sequoia) or later
* **Architecture:** Apple Silicon (M1 / M2 / M3 / M4 and newer) or Intel processors

---

## Installation

1. Go to the **[Releases](../../releases)** page and download the appropriate `.dmg` installer:
   * `MacInfo-vX.X.X-arm64.dmg` — for **Apple Silicon** Macs
   * `MacInfo-vX.X.X-x86_64.dmg` — for **Intel-based** Macs
   * `MacInfo-vX.X.X-universal.dmg` — **Universal** build (compatible with all Macs)
2. Open the downloaded `.dmg` file and drag **MacInfo** into your **Applications** folder.

<p align="center">
  <img src="screenshots/dmg-installer.png" alt="MacInfo DMG Installer" width="600">
</p>

### First Launch (Gatekeeper)
Because this app is not notarized with a paid Apple Developer certificate, macOS may block it on first launch:
* **Option 1 (System Settings):** Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.
* **Option 2 (Terminal):** Remove the quarantine attribute by running:
  ```bash
  xattr -cr "/Applications/MacInfo.app"
  ```

---

## Building from Source

### Prerequisites
* Xcode (with macOS 15 SDK)
* Python 3 and `dmgbuild`:
  ```bash
  pip3 install dmgbuild
  ```

### Build Instructions
```bash
git clone https://github.com/iTGower/MacInfo.git
cd MacInfo
chmod +x build.sh

# Build all targets (arm64, x86_64, universal)
./build.sh

# Or build a specific architecture only
./build.sh arm64
```

The compiled `.dmg` packages and `RELEASE_NOTES.md` will be generated inside the `build_output/` directory.

---

## License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.

## Author

**Made by opusiT** ([@iTGower](https://github.com))
