import AppKit
import IOBluetooth
import Foundation
import UniformTypeIdentifiers

enum ReportExportFormat: Int, CaseIterable {
    case markdown = 0
    case json = 1
    case text = 2

    var title: String {
        switch self {
        case .markdown: return "Markdown (.md)"
        case .json: return "JSON (.json)"
        case .text: return "Text (.txt)"
        }
    }

    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .json: return "json"
        case .text: return "txt"
        }
    }

    var contentType: UTType {
        switch self {
        case .markdown: return UTType(filenameExtension: "md") ?? .plainText
        case .json: return .json
        case .text: return .plainText
        }
    }
}

@MainActor
final class ReportSaveAccessoryController: NSObject {
    let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 64))
    let formatPopup = NSPopUpButton(frame: NSRect(x: 110, y: 34, width: 170, height: 24), pullsDown: false)
    let redactCheckbox = NSButton(checkboxWithTitle: L("Скрыть серийные номера, MAC и IP"), target: nil, action: nil)
    weak var panel: NSSavePanel?

    init(panel: NSSavePanel) {
        self.panel = panel
        super.init()

        let label = NSTextField(labelWithString: L("Формат:"))
        label.frame = NSRect(x: 16, y: 38, width: 90, height: 18)
        label.alignment = .right

        for fmt in ReportExportFormat.allCases {
            formatPopup.addItem(withTitle: fmt.title)
        }
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)

        redactCheckbox.frame = NSRect(x: 110, y: 8, width: 295, height: 20)
        redactCheckbox.state = .on

        containerView.addSubview(label)
        containerView.addSubview(formatPopup)
        containerView.addSubview(redactCheckbox)
    }

    var selectedFormat: ReportExportFormat {
        ReportExportFormat(rawValue: formatPopup.indexOfSelectedItem) ?? .markdown
    }

    var shouldRedact: Bool {
        redactCheckbox.state == .on
    }

    @objc private func formatChanged() {
        guard let panel else { return }
        let ext = selectedFormat.fileExtension
        let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.allowedContentTypes = [selectedFormat.contentType]
        panel.nameFieldStringValue = "\(base.isEmpty ? "MacInfo-report" : base).\(ext)"
    }
}

enum SystemReportExporter {
    @MainActor
    static func export(hardware: HardwareInfo, snapshot: SystemSnapshot) {
        let panel = NSSavePanel()
        panel.title = L("Экспортировать отчёт…")
        panel.nameFieldStringValue = "MacInfo-report.md"
        panel.allowedContentTypes = [ReportExportFormat.markdown.contentType]

        let accessory = ReportSaveAccessoryController(panel: panel)
        panel.accessoryView = accessory.containerView

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let format = accessory.selectedFormat
        let redact = accessory.shouldRedact

        let displays = DisplaysInspector.collect()
        let audio = HCAudio.shared.getAudioInfo()
        let btDevices: [(name: String, isConnected: Bool)] = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .filter { $0.isConnected() }
            .map { (name: $0.name ?? "Bluetooth Device", isConnected: true) }
        let volumes = StorageVolumeInspector.collectVolumes()

        let content: String
        switch format {
        case .markdown:
            content = renderMarkdown(hardware: hardware, snapshot: snapshot, displays: displays, audio: audio, bt: btDevices, volumes: volumes, redact: redact)
        case .json:
            content = renderJSON(hardware: hardware, snapshot: snapshot, displays: displays, audio: audio, bt: btDevices, volumes: volumes, redact: redact)
        case .text:
            content = renderPlainText(hardware: hardware, snapshot: snapshot, displays: displays, audio: audio, bt: btDevices, volumes: volumes, redact: redact)
        }

        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private static func mask(_ value: String?, redact: Bool) -> String {
        guard let value, !value.isEmpty, value != "—" else { return "—" }
        return redact ? "••••••••" : value
    }

    @MainActor
    private static func renderMarkdown(
        hardware: HardwareInfo,
        snapshot s: SystemSnapshot,
        displays: [ConnectedDisplayItem],
        audio: AudioInfo,
        bt: [(name: String, isConnected: Bool)],
        volumes: [MountedVolumeCardModel],
        redact: Bool
    ) -> String {
        var out: [String] = [
            "# MacInfo System Report",
            "",
            "- **Date:** \(Fmt.date(s.date))",
            "- **Model:** \(hardware.modelName) (`\(hardware.model)`)",
            "- **Serial Number:** \(mask(hardware.serial, redact: redact))",
            "- **OS:** \(hardware.os)",
            "- **Chip:** \(hardware.chip) (\(hardware.coreCount) cores)",
            "- **Memory:** \(Fmt.bytes(s.memory.used)) / \(Fmt.bytes(s.memory.total)) (\(s.memory.pressureLabel))",
            "- **Graphics:** \(hardware.graphics)",
            "",
            "## Live Telemetry",
            "",
            "| Metric | Value |",
            "| :--- | :--- |",
            "| CPU Load | \(Fmt.percent(s.cpu.usage)) (User \(Fmt.percent(s.cpu.user)), System \(Fmt.percent(s.cpu.system))) |",
            "| CPU Temperature | \(Fmt.temperature(s.cpuTemperature)) |",
            "| GPU Load | \(Fmt.percent(s.gpu)) |",
            "| Network | ↓ \(Fmt.rate(s.network.download)) / ↑ \(Fmt.rate(s.network.upload)) |",
            "| Battery | \(s.battery.present ? "\(Fmt.percent(s.battery.percentage)) (Health \(Fmt.percent(s.battery.health)), \(s.battery.cycles) cycles)" : "AC Power") |",
            ""
        ]

        if !displays.isEmpty {
            out += ["## Displays", ""]
            for d in displays {
                out.append("- **\(d.name)** — \(d.resolution) @ \(d.refreshRate)")
                for item in d.details {
                    out.append("  - \(item.key): \(item.value)")
                }
            }
            out.append("")
        }

        if !audio.codecName.isEmpty || !audio.driver.isEmpty {
            out += [
                "## Audio",
                "",
                "- **Driver / Transport:** \(audio.driver.isEmpty ? "—" : audio.driver)",
                "- **Codec / Product:** \(audio.codecName.isEmpty ? "—" : audio.codecName) \(audio.codecHex.isEmpty ? "" : "(\(audio.codecHex))")",
                "- **Vendor:** \(audio.vendorName.isEmpty ? "—" : audio.vendorName) \(audio.vendorHex.isEmpty ? "" : "(\(audio.vendorHex))")",
                "- **Layout ID:** \(audio.layoutId.isEmpty ? "—" : audio.layoutId)",
                ""
            ]
        }

        if !bt.isEmpty {
            out += ["## Bluetooth Devices", ""]
            for dev in bt {
                out.append("- **\(dev.name)** (Connected)")
            }
            out.append("")
        }

        if !volumes.isEmpty {
            out += ["## Storage Volumes", ""]
            for v in volumes {
                let osTag = v.installedSystem.map { " [\($0)]" } ?? ""
                out.append("- **\(v.name)** (`\(v.id)`) — \(v.filesystem)\(osTag): \(Fmt.bytes(v.free)) free / \(Fmt.bytes(v.total)) total")
            }
            out.append("")
        }

        if !s.fans.isEmpty {
            out += ["## Fans", ""]
            for f in s.fans {
                out.append("- **\(f.name):** \(Int(f.current)) RPM")
            }
            out.append("")
        }

        if !s.temperatures.isEmpty {
            out += ["## Thermal Sensors", "", "| Sensor | Key | Temperature |", "| :--- | :--- | :--- |"]
            for t in s.temperatures {
                out.append("| \(t.name) | `\(t.key)` | \(Fmt.temperature(t.value)) |")
            }
            out.append("")
        }

        return out.joined(separator: "\n")
    }

    @MainActor
    private static func renderPlainText(
        hardware: HardwareInfo,
        snapshot s: SystemSnapshot,
        displays: [ConnectedDisplayItem],
        audio: AudioInfo,
        bt: [(name: String, isConnected: Bool)],
        volumes: [MountedVolumeCardModel],
        redact: Bool
    ) -> String {
        var lines = [
            "MacInfo System Report",
            "Date: \(Fmt.date(s.date))",
            "Model: \(hardware.modelName) (\(hardware.model))",
            "Serial: \(mask(hardware.serial, redact: redact))",
            "OS: \(hardware.os)",
            "Chip: \(hardware.chip) (\(hardware.coreCount) cores)",
            "CPU: \(Fmt.percent(s.cpu.usage))",
            "Memory: \(Fmt.bytes(s.memory.used)) / \(Fmt.bytes(s.memory.total))",
            "Graphics: \(hardware.graphics)",
            "GPU: \(Fmt.percent(s.gpu))",
            "Battery: \(s.battery.present ? Fmt.percent(s.battery.percentage) : "AC Power")",
            ""
        ]
        if !displays.isEmpty {
            lines.append("Displays:")
            lines += displays.map { "  \($0.name): \($0.resolution) @ \($0.refreshRate)" }
            lines.append("")
        }
        if !audio.codecName.isEmpty || !audio.driver.isEmpty {
            lines.append("Audio: \(audio.driver) | \(audio.codecName) | Layout ID: \(audio.layoutId)")
            lines.append("")
        }
        if !bt.isEmpty {
            lines.append("Bluetooth:")
            lines += bt.map { "  \($0.name)" }
            lines.append("")
        }
        if !volumes.isEmpty {
            lines.append("Storage:")
            lines += volumes.map { "  \($0.name) (\($0.id)): \(Fmt.bytes($0.free)) free / \(Fmt.bytes($0.total))" }
            lines.append("")
        }
lines.append("Temperatures:")
lines += s.temperatures.map { "  \($0.name) [\($0.key)]: \(Fmt.temperature($0.value))" }
lines.append("")
lines.append("Fans:")
lines += s.fans.map { "  \($0.name): \(Int($0.current)) RPM" }
return lines.joined(separator: "\n")
}
@MainActor
private static func renderJSON(
hardware: HardwareInfo,
snapshot s: SystemSnapshot,
displays: [ConnectedDisplayItem],
audio: AudioInfo,
bt: [(name: String, isConnected: Bool)],
volumes: [MountedVolumeCardModel],
redact: Bool
) -> String {
let payload: [String: Any] = [
"generatedAt": ISO8601DateFormatter().string(from: s.date),
"privacyRedacted": redact,
"system": [
"modelName": hardware.modelName,
"modelIdentifier": hardware.model,
"serialNumber": mask(hardware.serial, redact: redact),
"os": hardware.os,
"chip": hardware.chip,
"coreCount": hardware.coreCount,
"graphics": hardware.graphics
],
"telemetry": [
"cpuUsagePercent": s.cpu.usage as Any? ?? NSNull(),
"cpuTemperatureC": s.cpuTemperature as Any? ?? NSNull(),
"memoryUsedBytes": s.memory.used,
"memoryTotalBytes": s.memory.total,
"gpuUsagePercent": s.gpu as Any? ?? NSNull(),
"networkDownloadBps": s.network.download as Any? ?? NSNull(),
"networkUploadBps": s.network.upload as Any? ?? NSNull()
],
"displays": displays.map { ["name": $0.name, "resolution": $0.resolution, "refreshRate": $0.refreshRate, "isBuiltIn": $0.isBuiltIn] },
"audio": [
"driver": audio.driver,
"codec": audio.codecName,
"vendor": audio.vendorName,
"layoutId": audio.layoutId
],
"bluetooth": bt.map { ["name": $0.name, "connected": $0.isConnected] },
"storage": volumes.map { ["name": $0.name, "mountPoint": $0.id, "filesystem": $0.filesystem, "totalBytes": $0.total, "freeBytes": $0.free, "installedOS": $0.installedSystem ?? ""] },
"fans": s.fans.map { ["name": $0.name, "rpm": Int($0.current)] },
"temperatures": s.temperatures.map { ["name": $0.name, "key": $0.key, "celsius": $0.value] }
]
guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
return "{}"
}
return String(decoding: data, as: UTF8.self)
}
}
