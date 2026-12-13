//
//  MacInfoWidgets.swift
//  MacInfoWidgets
//
//  Created by iTGemini on 28.11.2026.
//

import WidgetKit
import SwiftUI
import Darwin
import IOKit.ps

struct MacInfoEntry: TimelineEntry {
    let date: Date
    let data: WidgetSnapshot
}

enum WidgetSystemReader {
    static func readCurrent() -> WidgetSnapshot {
        let external = WidgetSnapshot.load()
        let cpu = external?.cpuUsage ?? readCPUUsage()
        let mem = readMemory()
        let disk = readDisk()
        let battery = readBattery()

        return WidgetSnapshot(
            updatedAt: .now,
            cpuUsage: cpu,
            memoryPercentage: mem.percentage,
            memoryUsedText: formatBytes(mem.used),
            memoryTotalText: formatBytes(mem.total),
            gpuUsage: external?.gpuUsage,
            cpuTemperature: external?.cpuTemperature,
            gpuTemperature: external?.gpuTemperature,
            ssdTemperature: external?.ssdTemperature,
            diskPercentage: disk.percentage,
            diskFreeText: formatBytes(disk.free),
            networkDownloadText: external?.networkDownloadText ?? "—",
            networkUploadText: external?.networkUploadText ?? "—",
            fanSpeed: external?.fanSpeed,
            batteryPercentage: battery.percentage,
            batteryPresent: battery.present,
            language: external?.language
        )
    }

    private static func readMemory() -> (used: UInt64, total: UInt64, percentage: Double) {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return (0, total, 0)
        }
        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(stats.active_count) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize
        let used = active + wired + compressed
        let pct = total > 0 ? (Double(used) / Double(total)) * 100.0 : 0
        return (used, total, min(100, max(0, pct)))
    }

    private static func readCPUUsage() -> Double? {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        let err = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCPUInfo)
        guard err == KERN_SUCCESS, let info = cpuInfo else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.size))
        }

        var totalUser: UInt64 = 0
        var totalSystem: UInt64 = 0
        var totalIdle: UInt64 = 0
        for i in 0..<Int(numCPUs) {
            let base = i * Int(CPU_STATE_MAX)
            totalUser += UInt64(info[base + Int(CPU_STATE_USER)]) + UInt64(info[base + Int(CPU_STATE_NICE)])
            totalSystem += UInt64(info[base + Int(CPU_STATE_SYSTEM)])
            totalIdle += UInt64(info[base + Int(CPU_STATE_IDLE)])
        }
        let totalTicks = totalUser + totalSystem + totalIdle
        guard totalTicks > 0 else { return nil }
        return (Double(totalUser + totalSystem) / Double(totalTicks)) * 100.0
    }

    private static func readDisk() -> (free: UInt64, percentage: Double) {
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity, total > 0 else {
            return (0, 0)
        }
        let free = UInt64(max(0, values.volumeAvailableCapacityForImportantUsage ?? 0))
        let used = UInt64(total) > free ? UInt64(total) - free : 0
        let pct = (Double(used) / Double(total)) * 100.0
        return (free, pct)
    }

    private static func readBattery() -> (present: Bool, percentage: Double) {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let first = sources.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, first)?.takeUnretainedValue() as? [String: Any],
              let current = desc[kIOPSCurrentCapacityKey] as? Int,
              let maxCap = desc[kIOPSMaxCapacityKey] as? Int, maxCap > 0 else {
            return (false, 0)
        }
        return (true, (Double(current) / Double(maxCap)) * 100.0)
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

struct MacInfoProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacInfoEntry {
        MacInfoEntry(date: .now, data: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (MacInfoEntry) -> Void) {
        completion(MacInfoEntry(date: .now, data: WidgetSystemReader.readCurrent()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MacInfoEntry>) -> Void) {
        let current = WidgetSystemReader.readCurrent()
        let entry = MacInfoEntry(date: .now, data: current)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 1, to: .now) ?? .now.addingTimeInterval(2.0)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }
}
struct MacInfoWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: MacInfoEntry

    private func tr(_ key: String) -> String {
        L10n.translate(key, language: entry.data.language ?? "system")
    }

    private func percentText(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(Int(value.rounded())) + "%"
    }

    private func tempText(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(Int(value.rounded())) + "°"
    }

    private var fanText: String? {
        guard let fan = entry.data.fanSpeed else { return nil }
        return String(fan) + " rpm"
    }

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemLarge:
            largeView
        default:
            mediumView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(.blue)
                Text("MacInfo")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(tempText(entry.data.cpuTemperature))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
                    .monospacedDigit()
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 7) {
                metricRow(title: "CPU", value: percentText(entry.data.cpuUsage), progress: (entry.data.cpuUsage ?? 0) / 100, color: .blue)
                metricRow(title: "RAM", value: percentText(entry.data.memoryPercentage), progress: (entry.data.memoryPercentage ?? 0) / 100, color: .purple.opacity(0.45))

                VStack(alignment: .leading, spacing: 2) {
                    compactChip(symbol: "arrow.down", text: entry.data.networkDownloadText, color: .green)
                    compactChip(symbol: "arrow.up", text: entry.data.networkUploadText, color: .cyan)
                }
            }
        }
        .padding(14)
    }

    private var mediumView: some View {
        let ssdTitle = "SSD (" + entry.data.diskFreeText + ")"
        let cpuTempLabel = "CPU " + tempText(entry.data.cpuTemperature)
        let gpuTempLabel = "GPU " + tempText(entry.data.gpuTemperature)
        let ssdTempLabel = "SSD " + tempText(entry.data.ssdTemperature)

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(.blue)
                    Text("MacInfo")
                        .font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                Text(entry.data.updatedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Grid(horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    metricRow(title: "CPU", value: percentText(entry.data.cpuUsage), progress: (entry.data.cpuUsage ?? 0) / 100, color: .blue)
                    metricRow(title: "RAM", value: percentText(entry.data.memoryPercentage), progress: (entry.data.memoryPercentage ?? 0) / 100, color: .purple.opacity(0.45))
                }
                GridRow {
                    metricRow(title: ssdTitle, value: percentText(entry.data.diskPercentage), progress: (entry.data.diskPercentage ?? 0) / 100, color: .orange)
                    if entry.data.batteryPresent {
                        metricRow(title: tr("Батарея"), value: percentText(entry.data.batteryPercentage), progress: (entry.data.batteryPercentage ?? 0) / 100, color: .green)
                    } else {
                        metricRow(title: "GPU", value: percentText(entry.data.gpuUsage), progress: (entry.data.gpuUsage ?? 0) / 100, color: .cyan)
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                compactChip(symbol: "thermometer.medium", text: cpuTempLabel, color: .orange)
                if entry.data.gpuTemperature != nil {
                    compactChip(symbol: "thermometer.medium", text: gpuTempLabel, color: .orange)
                }
                if entry.data.ssdTemperature != nil {
                    compactChip(symbol: "thermometer.medium", text: ssdTempLabel, color: .orange)
                }
                Spacer(minLength: 0)
                compactChip(symbol: "arrow.down", text: entry.data.networkDownloadText, color: .green)
                compactChip(symbol: "arrow.up", text: entry.data.networkUploadText, color: .cyan)
            }
        }
        .padding(14)
    }
    private var largeView: some View {
        let ramTitle = "RAM (" + entry.data.memoryUsedText + " / " + entry.data.memoryTotalText + ")"
        let ssdTitle = "SSD (" + String(format: tr("%@ свободно"), entry.data.diskFreeText) + ")"
        let coresText = String(ProcessInfo.processInfo.activeProcessorCount)

        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(.blue)
                    Text("MacInfo")
                        .font(.system(size: 14, weight: .semibold))
                }
                Spacer()
                Text(entry.data.updatedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(spacing: 9) {
                metricRow(title: "CPU", value: percentText(entry.data.cpuUsage), progress: (entry.data.cpuUsage ?? 0) / 100, color: .blue)
                metricRow(title: ramTitle, value: percentText(entry.data.memoryPercentage), progress: (entry.data.memoryPercentage ?? 0) / 100, color: .purple.opacity(0.45))
                metricRow(title: ssdTitle, value: percentText(entry.data.diskPercentage), progress: (entry.data.diskPercentage ?? 0) / 100, color: .orange)
                if entry.data.batteryPresent {
                    metricRow(title: tr("Батарея"), value: percentText(entry.data.batteryPercentage), progress: (entry.data.batteryPercentage ?? 0) / 100, color: .green)
                }
            }

            Divider()

            HStack(spacing: 10) {
                infoBadge(icon: "thermometer.medium", title: "CPU °C", value: tempText(entry.data.cpuTemperature))
                infoBadge(icon: "thermometer.medium", title: "GPU °C", value: tempText(entry.data.gpuTemperature))
                infoBadge(icon: "thermometer.medium", title: "SSD °C", value: tempText(entry.data.ssdTemperature))
            }

            HStack(spacing: 10) {
                infoBadge(icon: "arrow.down", title: "DL", value: entry.data.networkDownloadText)
                infoBadge(icon: "arrow.up", title: "UL", value: entry.data.networkUploadText)
                infoBadge(
                    icon: fanText == nil ? "cpu" : "fan",
                    title: fanText == nil ? tr("Ядра") : "Fan",
                    value: fanText ?? coresText
                )
            }
        }
        .padding(16)
    }

    private func compactChip(symbol: String, text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func metricRow(title: String, value: String, progress: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(value)
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.2))
                    Capsule()
                        .fill(color)
                        .frame(width: max(0, min(geo.size.width, geo.size.width * progress)))
                }
            }
            .frame(height: 5)
        }
    }

    private func infoBadge(icon: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

@main
struct MacInfoeWidgets: Widget {
    let kind: String = "MacInfoWidgets"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MacInfoProvider()) { entry in
            MacInfoWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .transaction { $0.animation = nil }
        }
        .configurationDisplayName("MacInfo")
        .description(L10n.translate("Мониторинг процессора, памяти и накопителя на рабочем столе.", language: WidgetSnapshot.load()?.language ?? "system"))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

