# Changelog

## - 2026-12-11

### Added
- **GitHub Releases Update Checker**: Check for updates from **MacInfo → Check for Updates…**, **Settings**, or **About**, plus optional silent background checks every 24 hours with architecture-matched `.dmg` asset selection (`arm64` / `x86_64` / `universal`).
- **Multi-Format System Report Export (`⌘⇧E`)**: Export complete hardware and telemetry reports in **Markdown (`.md`)**, **JSON (`.json`)**, or **Plain Text (`.txt`)** with an optional privacy toggle to redact serial numbers, MAC addresses, and local IPs.
- **Interactive Bluetooth Control Panel**: Toggle Bluetooth controller power on/off, connect or disconnect paired devices in one click, restart `bluetoothd`, and receive low-battery alerts (`< 15%`).
- **Live Network Diagnostics & Quick DNS**: Real-time Ping and Jitter sparkline to your gateway router and `1.1.1.1`, packet loss counter, one-click DNS switcher (`Auto DHCP`, `Cloudflare 1.1.1.1`, `Google 8.8.8.8`, `AdGuard DNS`), DNS cache flush, and Keychain Wi-Fi password reveal/copy.
- **Extended Audio Mixer & Mic Loopback**: Dedicated **Mute** button, Left/Right channel balance slider (`0.0–1.0`), sample rate switcher (`44.1 / 48 / 88.2 / 96 kHz`), full PCM format support (`Float32`, `Int16`, `Int24`, `Int32`) for USB microphones, and live microphone loopback monitoring.
- **Storage, OpenCore EFI & Peripheral Buses**: Top-5 largest folders analyzer per volume, automatic OpenCore version detection and `config.plist` shortcut on mounted EFI partitions, plus Optical Drive (`CD / DVD / Blu-ray`) and `Thunderbolt / USB4` bus inspectors.

