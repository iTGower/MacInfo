# Changelog

## - 2026-12-15

### Added
- Add ScreenRecorder using ScreenCaptureKit with 16-bit Linear PCM system/mic audio, multi-display support, and external USB camera compatibility
- Add Entire Screen + Camera mode with floating clickable circle/square PiP camera overlay
- Add SCScreenshotManager screenshots saving PNGs to ~/Pictures/MacInfo and copying to clipboard
- Add customizable 24/7 global hotkeys in SettingsView via Carbon RegisterEventHotKey
- Add Security segment in Applications tab auditing signatures, Gatekeeper quarantine, LaunchAgents/Daemons, and hidden Mach-O/script executables
- Add Heal (unquarantine + re-sign with Keychain certificate & notarization), Quarantine manager with one-click restore, Whitelist manager, and Touch ID/password confirmation before moving items to Trash
- Add Signing & Security section with Keychain identity picker and Gatekeeper toggle in SettingsView
- Restrict Frequent apps to installed bundles and reset counts on Mac reboot (kern.boottime)
- Add Scripts/Fix_MacInfo.command helper for SIP-disabled Intel/Hackintosh setups and update localizations (en, ru, de, es, zh-Hans)
