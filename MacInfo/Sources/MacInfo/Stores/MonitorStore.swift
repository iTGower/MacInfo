import SwiftUI
import Combine
import UniformTypeIdentifiers
import WidgetKit

struct MetricPoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
}

@MainActor
final class MonitorStore: ObservableObject {
    @Published var snapshot = SystemSnapshot()
    @Published var hardware = HardwareInfo()
    @Published var cpuHistory: [MetricPoint] = []
    @Published var memoryHistory: [MetricPoint] = []
    @Published var gpuHistory: [MetricPoint] = []
    @Published var downloadHistory: [MetricPoint] = []
    @Published var uploadHistory: [MetricPoint] = []
    @Published var temperatureHistory: [String: [MetricPoint]] = [:]
    @Published var fanHistory: [Int: [MetricPoint]] = [:]
    @Published var diskReadHistory: [String: [MetricPoint]] = [:]
    @Published var diskWriteHistory: [String: [MetricPoint]] = [:]
    @Published var batteryHistory: [MetricPoint] = []
    @Published var paused = false
    @Published var ready = false
    @Published var refreshing = false
    @Published var interval: Double = UserDefaults.standard.object(forKey: "refreshInterval") as? Double ?? 2 {
        didSet { UserDefaults.standard.set(interval, forKey: "refreshInterval") }
    }
    private let reader = TelemetryReader()
    private var monitorTask: Task<Void, Never>?
    private var lastWidgetReload: Date = .distantPast

    func start() {
        guard monitorTask == nil else { return }
        monitorTask = Task {
            await refresh()
            hardware = await reader.hardware()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                if !paused { await refresh() }
            }
        }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let sample = await reader.sample()
        snapshot = sample
        ready = true
        if let cpu = sample.cpu.usage { append(cpu, to: &cpuHistory, date: sample.date) }
        if sample.memory.total > 0 { append(sample.memory.percentage, to: &memoryHistory, date: sample.date) }
        if let gpu = sample.gpu { append(gpu, to: &gpuHistory, date: sample.date) }
        if let download = sample.network.download { append(download, to: &downloadHistory, date: sample.date) }
        if let upload = sample.network.upload { append(upload, to: &uploadHistory, date: sample.date) }
        if sample.battery.present { append(sample.battery.percentage, to: &batteryHistory, date: sample.date) }
        for io in sample.diskIO {
            if let value = io.readRate {
                var points = diskReadHistory[io.id] ?? []; append(value, to: &points, date: sample.date); diskReadHistory[io.id] = points
            }
            if let value = io.writeRate {
                var points = diskWriteHistory[io.id] ?? []; append(value, to: &points, date: sample.date); diskWriteHistory[io.id] = points
            }
        }
        for sensor in sample.temperatures {
            var history = temperatureHistory[sensor.id] ?? []
            append(sensor.value, to: &history, date: sample.date)
            temperatureHistory[sensor.id] = history
        }
        for fan in sample.fans {
            var history = fanHistory[fan.id] ?? []
            append(fan.current, to: &history, date: sample.date)
            fanHistory[fan.id] = history
        }
        syncWidget(with: sample)
    }

    private func syncWidget(with s: SystemSnapshot) {
        let widgetData = WidgetSnapshot(
            updatedAt: s.date,
            cpuUsage: s.cpu.usage,
            memoryPercentage: s.memory.total > 0 ? s.memory.percentage : nil,
            memoryUsedText: Fmt.bytes(s.memory.used),
            memoryTotalText: Fmt.bytes(s.memory.total),
            gpuUsage: s.gpu,
            cpuTemperature: s.cpuTemperature,
            diskPercentage: s.disks.first?.percentage,
            diskFreeText: s.disks.first.map { Fmt.bytes($0.free) } ?? "—",
            networkDownloadText: Fmt.rate(s.network.download),
            networkUploadText: Fmt.rate(s.network.upload),
            fanSpeed: s.fans.first.map { Int($0.current.rounded()) },
            batteryPercentage: s.battery.percentage,
            batteryPresent: s.battery.present,
            language: L10n.language
        )
        widgetData.save()

        // Меняем 300 на 2 (или на interval)
        if Date().timeIntervalSince(lastWidgetReload) >= 2.0 {
            lastWidgetReload = Date()
            WidgetCenter.shared.reloadTimelines(ofKind: "MacInfoWidgets")
        }
    }

    private func append(_ value: Double, to points: inout [MetricPoint], date: Date) {
        points.append(MetricPoint(date: date, value: value))
        if points.count > 90 { points.removeFirst(points.count - 90) }
    }

    func exportReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacInfo-report.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let s = snapshot
        let lines = [L("MacInfo · Отчёт о системе"), L("Дата: \(Fmt.date(s.date))"), L("Модель: \(hardware.modelName) (\(hardware.model))"), L("Система: \(hardware.os)"), L("Процессор: \(hardware.chip)"), L("Ядра: \(hardware.coreCount)"), "CPU: \(Fmt.percent(s.cpu.usage))", L("Память: \(Fmt.bytes(s.memory.used)) / \(Fmt.bytes(s.memory.total))"), L("Графика: \(hardware.graphics)"), "GPU: \(Fmt.percent(s.gpu))", L("Батарея: \(s.battery.present ? Fmt.percent(s.battery.percentage) : L("Отсутствует"))"), L("Состояние батареи: \(Fmt.percent(s.battery.health))"), L("Циклы: \(s.battery.cycles)"), "", L("Температуры:")] + s.temperatures.map { "\($0.name) [\($0.key)]: \(Fmt.temperature($0.value))" } + ["", L("Вентиляторы:")] + s.fans.map { "\($0.name): \(Int($0.current)) RPM" }
        do { try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
        catch { NSAlert(error: error).runModal() }
    }
}
