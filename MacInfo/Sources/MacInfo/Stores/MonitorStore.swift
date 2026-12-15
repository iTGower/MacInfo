import SwiftUI
import Combine
import UniformTypeIdentifiers
import WidgetKit

struct MetricPoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
}

struct FrequentAppItem: Identifiable {
    let bundleID: String
    let name: String
    let url: URL
    let count: Int
    var id: String { bundleID }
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
    @Published var runningApps: [NSRunningApplication] = []
    @Published var frequentApps: [FrequentAppItem] = []
    @Published var refreshing = false
    @Published var interval: Double = UserDefaults.standard.object(forKey: "refreshInterval") as? Double ?? 2 {
        didSet { UserDefaults.standard.set(interval, forKey: "refreshInterval") }
    }
    private let reader = TelemetryReader()
    private var monitorTask: Task<Void, Never>?
    private var lastWidgetReload: Date = .distantPast
    private var workspaceObservers: [NSObjectProtocol] = []

    func start() {
        setupWorkspaceTracking()
        HotkeyManager.shared.start()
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
        let gpuTemp = Self.maxSensorValue(in: s.temperatures, matching: ["gpu", "gfx", "radeon", "tg0"])
        let ssdTemp = Self.maxSensorValue(in: s.temperatures, matching: ["ssd", "nvme", "nand", "disk", "drive", "smart", "th0"])

        let widgetData = WidgetSnapshot(
            updatedAt: s.date,
            cpuUsage: s.cpu.usage,
            memoryPercentage: s.memory.total > 0 ? s.memory.percentage : nil,
            memoryUsedText: Fmt.bytes(s.memory.used),
            memoryTotalText: Fmt.bytes(s.memory.total),
            gpuUsage: s.gpu,
            cpuTemperature: s.cpuTemperature,
            gpuTemperature: gpuTemp,
            ssdTemperature: ssdTemp,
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

    private static func maxSensorValue<S: Sequence>(in sensors: S, matching keywords: [String]) -> Double?
    where S.Element: Identifiable, S.Element.ID: CustomStringConvertible {
        let values: [Double] = sensors.compactMap { sensor in
            let key = sensor.id.description.lowercased()
            guard keywords.contains(where: { key.contains($0) }) else { return nil }
            for child in Mirror(reflecting: sensor).children where child.label == "value" {
                if let val = child.value as? Double, val > 0, val < 130 {
                    return val
                }
            }
            return nil
        }
        return values.max()
    }

    private func append(_ value: Double, to points: inout [MetricPoint], date: Date) {
        points.append(MetricPoint(date: date, value: value))
        if points.count > 90 { points.removeFirst(points.count - 90) }
    }

    func exportReport() {
        SystemReportExporter.export(hardware: hardware, snapshot: snapshot)
    }

    private func currentBootEpoch() -> TimeInterval {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        if sysctl(&mib, 2, &tv, &size, nil, 0) == 0, tv.tv_sec > 0 {
            return TimeInterval(tv.tv_sec)
        }
        return Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
    }

    private func resetFrequentAppsIfRebooted() {
        let bootKey = "macinfo_frequent_boot_epoch"
        let countsKey = "macinfo_frequent_app_counts"
        let currentBoot = currentBootEpoch()
        let savedBoot = UserDefaults.standard.double(forKey: bootKey)
        if savedBoot == 0 || abs(currentBoot - savedBoot) > 5 {
            UserDefaults.standard.removeObject(forKey: countsKey)
            UserDefaults.standard.set(currentBoot, forKey: bootKey)
        }
    }

    func setupWorkspaceTracking() {
        resetFrequentAppsIfRebooted()
        reloadApplications()
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let launchObs = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                if let app { self?.recordAppLaunch(app) }
                self?.reloadApplications()
            }
        }
        let termObs = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadApplications()
            }
        }
        workspaceObservers = [launchObs, termObs]
    }

    private func isHelperLike(name: String, bundleID: String, path: String?) -> Bool {
        let lowerName = name.lowercased()
        let lowerBid = bundleID.lowercased()
        let blockedTokens = ["helper", "agent", "daemon", "updater", "launcher", "renderer", "plugin", "service", "crashpad"]
        if blockedTokens.contains(where: { lowerName.contains($0) || lowerBid.contains($0) }) {
            return true
        }
        if let path {
            let lowerPath = path.lowercased()
            if lowerPath.hasPrefix("/system/")
                || lowerPath.contains(".xpc/")
                || lowerPath.contains("/contents/helpers/")
                || lowerPath.contains("/contents/frameworks/")
                || lowerPath.contains("/contents/library/loginitems/") {
                return true
            }
        }
        return false
    }

    private func isTrackableUserApp(_ app: NSRunningApplication) -> Bool {
        guard app.activationPolicy == .regular || app.activationPolicy == .accessory,
              let bid = app.bundleIdentifier,
              bid != Bundle.main.bundleIdentifier,
              !bid.hasPrefix("com.apple.") else { return false }
        let name = app.localizedName ?? ""
        return !isHelperLike(name: name, bundleID: bid, path: app.bundleURL?.path)
    }

    func recordAppLaunch(_ app: NSRunningApplication) {
        resetFrequentAppsIfRebooted()
        guard isTrackableUserApp(app),
              let bid = app.bundleIdentifier else { return }
        let key = "macinfo_frequent_app_counts"
        var counts = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        counts[bid, default: 0] += 1
        UserDefaults.standard.set(counts, forKey: key)
    }

    func reloadApplications() {
        let all = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular || $0.activationPolicy == .accessory }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        runningApps = all

        let key = "macinfo_frequent_app_counts"
        var counts = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        let myBundle = Bundle.main.bundleIdentifier
        var seeded = false

        for app in all where isTrackableUserApp(app) {
            guard let bid = app.bundleIdentifier,
                  let bURL = app.bundleURL,
                  !bURL.path.contains("/.Trash/"),
                  FileManager.default.fileExists(atPath: bURL.path) else { continue }
            if counts[bid] == nil {
                counts[bid] = 1
                seeded = true
            }
        }
        if seeded {
            UserDefaults.standard.set(counts, forKey: key)
        }

        var cleanedCounts = counts
        var removedStale = false
        frequentApps = counts.compactMap { bid, cnt in
            let userAppsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path + "/"
            guard bid != myBundle,
                  !bid.hasPrefix("com.apple."),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid),
                  (url.path.hasPrefix("/Applications/") || url.path.hasPrefix(userAppsDir) || url.path.hasPrefix("/System/Applications/")),
                  FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Info.plist").path) else {
                cleanedCounts.removeValue(forKey: bid)
                removedStale = true
                return nil
            }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            if isHelperLike(name: name, bundleID: bid, path: url.path) {
                cleanedCounts.removeValue(forKey: bid)
                removedStale = true
                return nil
            }
            return FrequentAppItem(bundleID: bid, name: name, url: url, count: cnt)
        }
        .sorted { $0.count == $1.count ? ($0.name < $1.name) : ($0.count > $1.count) }
        if removedStale {
            UserDefaults.standard.set(cleanedCounts, forKey: key)
        }
    }
}
