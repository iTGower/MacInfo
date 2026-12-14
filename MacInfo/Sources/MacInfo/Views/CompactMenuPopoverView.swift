import SwiftUI
import AppKit
import Charts

private enum MenuPopoverTab: String, CaseIterable, Identifiable {
    case monitor
    case apps
    case audio
    case fan
    var id: Self { self }

    var localizedTitle: String {
        switch self {
        case .monitor: return L("Монитор")
        case .apps: return L("Приложения")
        case .fan: return L("Вентилятор")
        case .audio: return L("Аудио")
        }
    }
}

private enum MenuAppsFilter: String, CaseIterable, Identifiable {
    case open
    case background
    case frequent
    var id: Self { self }

    var localizedTitle: String {
        switch self {
        case .open: return L("Открытые")
        case .background: return L("Фоновые")
        case .frequent: return L("Частые")
        }
    }
}

private struct FrequentAppItem: Identifiable {
    let bundleID: String
    let name: String
    let url: URL
    let count: Int
    var id: String { bundleID }
}

struct CompactMenuPopoverView: View {
    @EnvironmentObject var monitor: MonitorStore
    @ObservedObject private var audioManager = AudioDeviceManager.shared
    @StateObject private var updater = AppUpdateChecker.shared
    @Environment(\.openWindow) private var openWindow

    @State private var tab: MenuPopoverTab = .monitor
    @State private var appsFilter: MenuAppsFilter = .open
    @State private var manualFan = false
    @State private var targetRPM: Double = 1000
    @State private var fanTargets: [Int: Double] = [:]
    @State private var selectedFanIndex: Int? = nil
    @State private var runningApps: [NSRunningApplication] = []
    @State private var frequentApps: [FrequentAppItem] = []

    var body: some View {
        VStack(spacing: 10) {
            appBrandHeader

            Picker("", selection: $tab) {
                ForEach(MenuPopoverTab.allCases) { item in
                    Text(item.localizedTitle).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            statusHeader

            activeTabContent

            bottomBar
        }
        .padding(12)
        .frame(width: 388)
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                recordAppLaunch(app)
                reloadApps()
            }
        }
        .onAppear {
            reloadApps()
            if let current = monitor.snapshot.fans.first?.current, current >= 1000 {
                targetRPM = current
            }
        }
        .onChange(of: tab) { oldValue, next in
            if next == .apps { reloadApps() }
            if next == .audio {
                if let u = audioManager.lastRecordingURL, !FileManager.default.fileExists(atPath: u.path) {
                    audioManager.lastRecordingURL = nil
                }
                if let u = audioManager.lastVideoURL, !FileManager.default.fileExists(atPath: u.path) {
                    audioManager.lastVideoURL = nil
                }
                if let u = audioManager.latestMediaURL, !FileManager.default.fileExists(atPath: u.path) {
                    audioManager.latestMediaURL = nil
                }
                audioManager.updateVolumeFromSystem(isInput: true)
                audioManager.activateInputTab()
            } else if oldValue == .audio && !audioManager.isRecording && !audioManager.isRecordingVideo {
                audioManager.deactivateInputTab()
            }
        }
    }

    private var appBrandHeader: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 1) {
                Text("MacInfo")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(L("Версия")) \(AppInfo.version)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 6)

            Button {
                updater.checkNow()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(versionBadgeColor)
                        .frame(width: 6, height: 6)
                    Text(versionBadgeText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(versionBadgeColor)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.65), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 11))
        .onAppear {
            updater.checkIfNeeded()
        }
    }

    private var versionBadgeText: String {
        switch updater.state {
        case .checking:
            return "..."
        case let .updateAvailable(version, _, _):
            return "↑ \(version)"
        case .failed:
            return "v\(AppInfo.version)"
        case let .upToDate(version):
            return "✓ \(version)"
        case .idle:
            return "✓ \(AppInfo.version)"
        }
    }

    private var versionBadgeColor: Color {
        switch updater.state {
        case .updateAvailable:
            return .orange
        case .failed:
            return .secondary
        default:
            return .green
        }
    }

    @ViewBuilder
    private var activeTabContent: some View {
        switch tab {
        case .monitor:
            monitorTab
        case .apps:
            appsTab
        case .fan:
            fanTab
        case .audio:
            audioTab
        }
    }

    private var statusHeader: some View {
        HStack(spacing: 6) {
            Text("MacInfo · \(uptimeText)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            HStack(spacing: 5) {
                Circle()
                    .fill(manualFan ? .orange : .green)
                    .frame(width: 6, height: 6)
                Text(manualFan ? L("Ручной режим") : L("Всё в норме"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(manualFan ? .orange : .green)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary.opacity(0.6), in: Capsule())
        }
    }

    private var monitorTab: some View {
        let s = monitor.snapshot
        let diskPct = s.disks.first?.percentage ?? 0
        let diskFree = s.disks.first.map { Fmt.bytes($0.free) } ?? "—"
        let gpuTemp = sensorMax(matching: ["gpu", "gfx", "radeon", "tg0"])
        let ssdTemp = sensorMax(matching: ["ssd", "nvme", "nand", "disk", "drive", "smart", "th0"])
        let fanRPM = s.fans.first.map { "\(Int($0.current.rounded())) rpm" } ?? "—"

        return VStack(spacing: 9) {
            HStack(spacing: 8) {
                ringCard(
                    title: "CPU",
                    subtitle: s.cpuTemperature.map { "\(Int($0.rounded())) °C" } ?? "—",
                    percent: s.cpu.usage ?? 0,
                    color: .blue
                )
                ringCard(
                    title: "RAM",
                    subtitle: Fmt.bytes(s.memory.used),
                    percent: s.memory.total > 0 ? s.memory.percentage : 0,
                    color: .purple
                )
                ringCard(
                    title: "Disk",
                    subtitle: diskFree,
                    percent: diskPct,
                    color: .orange
                )
            }

            HStack(spacing: 8) {
                miniStat(title: L("Всего ОЗУ"), value: Fmt.bytes(s.memory.total))
                miniStat(title: L("Занято"), value: Fmt.bytes(s.memory.used))
                miniStat(title: "GPU", value: s.gpu.map { "\(Int($0.rounded()))%" } ?? "—")
                miniStat(title: "GPU °C", value: gpuTemp.map { "\(Int($0.rounded()))°" } ?? "—")
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Температуры"))
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Text("Fan \(fanRPM)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                HStack(spacing: 10) {
                    tempBar(title: "CPU", celsius: s.cpuTemperature, color: .green)
                    tempBar(title: "SSD", celsius: ssdTemp, color: .orange)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 8) {
                networkCard(
                    symbol: "arrow.down",
                    title: L("Загрузка"),
                    rateText: Fmt.rate(s.network.download),
                    points: monitor.downloadHistory,
                    color: .cyan
                )
                networkCard(
                    symbol: "arrow.up",
                    title: L("Отправка"),
                    rateText: Fmt.rate(s.network.upload),
                    points: monitor.uploadHistory,
                    color: .blue
                )
            }
        }
    }

    private var appsTab: some View {
        let filtered = filteredApps
        let regularCount = runningApps.filter { $0.activationPolicy == .regular }.count

        return VStack(spacing: 8) {
            Picker("", selection: $appsFilter) {
                ForEach(MenuAppsFilter.allCases) { item in
                    Text(item.localizedTitle).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 8) {
                miniStat(title: L("Приложения"), value: "\(regularCount)")
                miniStat(title: L("Процессы"), value: "\(runningApps.count)")
                miniStat(title: "CPU", value: monitor.snapshot.cpu.usage.map { "\(Int($0.rounded()))%" } ?? "—")
                miniStat(title: "RAM", value: Fmt.bytes(monitor.snapshot.memory.used))
            }

            ScrollView {
                LazyVStack(spacing: 6) {
                    if appsFilter == .frequent {
                        ForEach(frequentApps.prefix(24)) { item in
                            HStack(spacing: 8) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Text("\(item.count)×")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                Spacer()
                                Button(L("Открыть")) {
                                    let cfg = NSWorkspace.OpenConfiguration()
                                    cfg.activates = true
                                    NSWorkspace.shared.openApplication(at: item.url, configuration: cfg) { _, _ in
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { reloadApps() }
                                    }
                                }
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                        }
                    } else {
                        ForEach(filtered.prefix(24), id: \.processIdentifier) { app in
                            HStack(spacing: 8) {
                                if let icon = app.icon {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 20, height: 20)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.localizedName ?? "App")
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Text("PID \(app.processIdentifier)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                Spacer()
                                Button(L("Закрыть")) {
                                    app.terminate()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { reloadApps() }
                                }
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            .frame(height: 196)
        }
    }

    private var fanTab: some View {
        let fans = monitor.snapshot.fans
        let cpuTemp = monitor.snapshot.cpuTemperature

        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                bigTile(
                    title: L("Вентилятор"),
                    value: "\(fans.count)",
                    progress: fans.isEmpty ? 0 : 1,
                    color: .cyan
                )
                bigTile(
                    title: "CPU",
                    value: cpuTemp.map { "\(Int($0.rounded())) °C" } ?? "—",
                    progress: (cpuTemp ?? 0) / 100,
                    color: .green
                )
            }

            Picker("", selection: $manualFan) {
                Text(L("Авто")).tag(false)
                Text(L("Вручную")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: manualFan) { _, isManual in
                if isManual {
                    for (idx, fan) in fans.enumerated() {
                        let minB = max(400.0, (fan.minimum ?? 1000))
                        let maxB = max(minB + 200.0, (fan.maximum ?? 4900))
                        let rpm = min(max(fanTargets[idx] ?? fan.current, minB), maxB)
                        fanTargets[idx] = rpm
                        applySingleFan(index: idx, rpm: rpm, isManual: true)
                    }
                } else {
                    applyPresetMode(.silent, rpm: nil)
                }
            }

            if fans.isEmpty {
                Text("—")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(Array(fans.enumerated()), id: \.element.id) { idx, fan in
                            let minB = max(400.0, (fan.minimum ?? 1000))
                            let maxB = max(minB + 200.0, (fan.maximum ?? 4900))
                            let currentRPM = Int(fan.current.rounded())
                            let sliderBinding = Binding<Double>(
                                get: {
                                    min(max(fanTargets[idx] ?? fan.current, minB), maxB)
                                },
                                set: { newVal in
                                    fanTargets[idx] = newVal
                                    if manualFan {
                                        applySingleFan(index: idx, rpm: newVal, isManual: true)
                                    }
                                }
                            )

                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("\(L("Вентилятор")) \(idx + 1)")
                                        .font(.system(size: 11, weight: .semibold))
                                    Spacer()
                                    Text("\(currentRPM) → \(Int(sliderBinding.wrappedValue.rounded())) rpm")
                                        .font(.system(size: 11, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(manualFan ? .primary : .secondary)
                                }
                                Slider(value: sliderBinding, in: minB...maxB, step: 50)
                                    .disabled(!manualFan)
                                HStack {
                                    Text("Min. \(Int(minB))")
                                    Spacer()
                                    Text("Max. \(Int(maxB))")
                                }
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                            }
                            .padding(9)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .frame(height: fans.count > 2 ? 215 : CGFloat(fans.count) * 76)
                .onChange(of: fans.map(\.id)) { _, validIDs in
                    let count = validIDs.count
                    fanTargets = fanTargets.filter { $0.key < count }
                }
            }

            HStack(spacing: 6) {
                fanPresetRatioButton(title: L("Авто"), ratio: nil, preset: .silent)
                fanPresetRatioButton(title: L("Тихий"), ratio: 0.15, preset: .silent)
                fanPresetRatioButton(title: L("Баланс"), ratio: 0.45, preset: .balanced)
                fanPresetRatioButton(title: L("Игры"), ratio: 0.88, preset: .gaming)
            }

            Text(L("При выходе из приложения или перегреве управление вернётся в авторежим."))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private func applySingleFan(index: Int, rpm: Double, isManual: Bool) {
        let store = FanControlStore.shared
        if isManual {
            store.setManualTarget(fanIndex: index, rpm: Int(rpm.rounded()))
        } else {
            store.clearManualTargets(fanCount: max(1, monitor.snapshot.fans.count))
        }
    }

    private func fanPresetRatioButton(title: String, ratio: Double?, preset: FanCurvePreset) -> some View {
        Button(title) {
            let fans = monitor.snapshot.fans
            guard let ratio else {
                applyPresetMode(preset, rpm: nil)
                return
            }
            manualFan = true
            for (idx, fan) in fans.enumerated() {
                let minB = max(400.0, (fan.minimum ?? 1000))
                let maxB = max(minB + 200.0, (fan.maximum ?? 4900))
                let rpm = minB + (maxB - minB) * ratio
                fanTargets[idx] = rpm
                applySingleFan(index: idx, rpm: rpm, isManual: true)
            }
        }
        .controlSize(.mini)
        .buttonStyle(.borderedProminent)
        .tint((ratio == nil && !manualFan) ? .accentColor : .secondary.opacity(0.35))
        .frame(maxWidth: .infinity)
    }

    private var audioTab: some View {
        let level: Double = min(1.0, max(0.0, Double(audioManager.inputLevel)))
        let levelPct: Int = Int((level * 100.0).rounded())
        let audioTimer = String(format: "%02d:%02d", Int(audioManager.recordingDuration) / 60, Int(audioManager.recordingDuration) % 60)
        let videoTimer = String(format: "%02d:%02d", Int(audioManager.videoRecordingDuration) / 60, Int(audioManager.videoRecordingDuration) % 60)
        let active = audioManager.isRecording || audioManager.isRecordingVideo
        let barColor: Color = active ? Color(red: 0.20, green: 0.56, blue: 0.36) : Color(red: 0.22, green: 0.44, blue: 0.72)

        return VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(L("Уровень входа"))
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("\(levelPct)%")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(barColor.opacity(0.18))
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(CGFloat(0), geo.size.width * CGFloat(level)))
                        }
                    }
                    .frame(height: 6)
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(L("Громкость входа"))
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("\(Int((audioManager.inputVolume * 100).rounded()))%")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: audioManager.inputVolume <= 0.001 ? "mic.slash" : "mic")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { Double(audioManager.inputVolume) },
                                set: { audioManager.inputVolume = Float($0) }
                            ),
                            in: 0...1
                        )
                        .controlSize(.small)
                    }
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 8) {
                Button {
                    audioManager.toggleRecording()
                } label: {
                    Label(audioManager.isRecording ? audioTimer : L("Запись"), systemImage: audioManager.isRecording ? "stop.circle.fill" : "mic.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(audioManager.isRecording ? Color(red: 0.72, green: 0.24, blue: 0.24) : Color(red: 0.22, green: 0.44, blue: 0.72))

                Button {
                    audioManager.toggleVideoRecording()
                } label: {
                    Label(audioManager.isRecordingVideo ? videoTimer : L("Видео"), systemImage: audioManager.isRecordingVideo ? "stop.circle.fill" : "video.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(audioManager.isRecordingVideo ? Color(red: 0.72, green: 0.24, blue: 0.24) : Color(red: 0.22, green: 0.44, blue: 0.72))
            }
            .controlSize(.small)

            HStack(spacing: 8) {
                Button {
                    let musicDir = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Music/MacInfo", isDirectory: true)
                    try? FileManager.default.createDirectory(at: musicDir, withIntermediateDirectories: true)
                    if let url = audioManager.lastRecordingURL, FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        NSWorkspace.shared.open(musicDir)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                        Text(audioManager.lastRecordingURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.lastPathComponent : nil } ?? L("Музыка"))
                            .font(.system(size: 10))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Button {
                    let moviesDir = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Movies/MacInfo", isDirectory: true)
                    try? FileManager.default.createDirectory(at: moviesDir, withIntermediateDirectories: true)
                    if let url = audioManager.lastVideoURL, FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        NSWorkspace.shared.open(moviesDir)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Spacer(minLength: 0)
                        Text(audioManager.lastVideoURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.lastPathComponent : nil } ?? L("Фильмы"))
                            .font(.system(size: 10))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button(L("Мониторинг системы")) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
            .frame(maxWidth: .infinity)

            Button(L("Системные настройки")) {
                if let url = URL(string: "x-apple.systempreferences:") {
                    NSWorkspace.shared.open(url)
                }
            }
            .frame(maxWidth: .infinity)

            Button {
                AppDelegate.closeMenuBarExtra()
                openWindow(id: "main")
                if let existing = NSApp.windows.first(where: { $0.canBecomeMain && !$0.className.contains("MenuBar") && !$0.className.contains("StatusBar") }) {
                    existing.deminiaturize(nil)
                    existing.makeKeyAndOrderFront(nil)
                }
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gearshape")
            }

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
        }
        .controlSize(.small)
    }

    private var filteredApps: [NSRunningApplication] {
        let myBundle = Bundle.main.bundleIdentifier
        return runningApps.filter { app in
            guard app.bundleIdentifier != myBundle else { return false }
            switch appsFilter {
            case .open:
                return app.activationPolicy == .regular
            case .background:
                return app.activationPolicy == .accessory
            case .frequent:
                return false
            }
        }
    }

    private var uptimeText: String {
        let totalMinutes = Int(ProcessInfo.processInfo.systemUptime) / 60
        return "\(totalMinutes / 60) \(L("ч")) \(totalMinutes % 60) \(L("мин"))"
    }

    private func recordAppLaunch(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, let bid = app.bundleIdentifier, bid != Bundle.main.bundleIdentifier else { return }
        let key = "macinfo_frequent_app_counts"
        var counts = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        counts[bid, default: 0] += 1
        UserDefaults.standard.set(counts, forKey: key)
    }

    private func reloadApps() {
        let all = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular || $0.activationPolicy == .accessory }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        runningApps = all

        let key = "macinfo_frequent_app_counts"
        var counts = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        let myBundle = Bundle.main.bundleIdentifier
        var seeded = false

        for app in all where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, bid != myBundle else { continue }
            if counts[bid] == nil { counts[bid] = 1; seeded = true }
        }

        if counts.isEmpty {
            let dirs = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
            for dir in dirs {
                let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                for url in items where url.pathExtension == "app" {
                    if let b = Bundle(url: url), let bid = b.bundleIdentifier, bid != myBundle, counts[bid] == nil {
                        counts[bid] = 1; seeded = true
                    }
                }
            }
        }

        if seeded { UserDefaults.standard.set(counts, forKey: key) }

        frequentApps = counts.compactMap { bid, cnt in
            guard bid != myBundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return FrequentAppItem(bundleID: bid, name: name, url: url, count: cnt)
        }.sorted { $0.count == $1.count ? ($0.name < $1.name) : ($0.count > $1.count) }
    }

    private func sensorMax(matching keywords: [String]) -> Double? {
        monitor.snapshot.temperatures
            .filter { sensor in
                let key = sensor.id.lowercased()
                return keywords.contains(where: { key.contains($0) }) && sensor.value > 0 && sensor.value < 130
            }
            .map(\.value)
            .max()
    }

    private func ringCard(title: String, subtitle: String, percent: Double, color: Color) -> some View {
        let clamped = max(0, min(1, percent / 100))
        return VStack(spacing: 5) {
            ZStack {
                Circle().stroke(color.opacity(0.2), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(percent.rounded()))%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }
            .frame(width: 52, height: 52)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .padding(.horizontal, 4)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func miniStat(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(7)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }

    private func bigTile(title: String, value: String, progress: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
            Capsule()
                .fill(color.opacity(0.2))
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule()
                            .fill(color)
                            .frame(width: max(0, min(geo.size.width, geo.size.width * progress)))
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func tempBar(title: String, celsius: Double?, color: Color) -> some View {
        let ratio = max(0, min(1, (celsius ?? 0) / 100))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(celsius.map { "\(Int($0.rounded())) °C" } ?? "—")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
GeometryReader { geo in
ZStack(alignment: .leading) {
Capsule().fill(color.opacity(0.2))
Capsule().fill(color).frame(width: geo.size.width * ratio)
}
}
.frame(height: 4)
}
}
private func networkCard(symbol: String, title: String, rateText: String, points: [MetricPoint], color: Color) -> some View {
VStack(alignment: .leading, spacing: 4) {
HStack(spacing: 4) {
Image(systemName: symbol)
.font(.system(size: 9, weight: .bold))
.foregroundStyle(color)
Text(title)
.font(.system(size: 10))
.foregroundStyle(.secondary)
Spacer()
Text(rateText)
.font(.system(size: 10, weight: .semibold))
.monospacedDigit()
.lineLimit(1)
}
Chart(points) { pt in
LineMark(
x: .value("t", pt.date),
y: .value("v", pt.value)
)
.foregroundStyle(color)
}
.chartXAxis(.hidden)
.chartYAxis(.hidden)
.frame(height: 26)
}
.padding(8)
.background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
}

    private var maxSensorTemp: Double {
        let temps = monitor.snapshot.temperatures.map(\.value).filter { $0 > 0 && $0 < 130 }
        return temps.max() ?? (monitor.snapshot.cpuTemperature ?? 0)
    }

    private func applyPresetMode(_ preset: FanCurvePreset, rpm: Double?) {
        let fans = monitor.snapshot.fans
        let store = FanControlStore.shared
        if rpm == nil {
            manualFan = false
            store.clearManualTargets(fanCount: max(1, fans.count))
        } else {
            manualFan = true
            var targets: [Int: Int] = [:]
            for (idx, fan) in fans.enumerated() {
                let minB = max(400.0, Double(fan.minimum ?? 1000))
                let maxB = max(minB + 200.0, Double(fan.maximum ?? 4900))
                let clamped = min(max(rpm ?? fan.current, minB), maxB)
                fanTargets[idx] = clamped
                targets[idx] = Int(clamped.rounded())
            }
            store.setManualTargets(targets)
        }
    }

    private func applyManualRpm(_ rpm: Double) {
        let fans = monitor.snapshot.fans
        let store = FanControlStore.shared
        _ = store.ensureHelperRegistered()
        let pct = max(0, min(100, ((rpm - 1000) / (4900 - 1000)) * 100))
        store.controlMode = .constant
        store.constantPercent = pct
        UserDefaults.standard.set(pct, forKey: "macinfo_fan_constant_percent")
        store.sync(fans: fans, maxTemp: maxSensorTemp)
    }

    private func fanPresetButton(title: String, rpm: Double?, preset: FanCurvePreset) -> some View {
        let isSelected = rpm == nil ? !manualFan : (manualFan && Int(targetRPM) == Int(rpm!))
        return Button(title) {
            applyPresetMode(preset, rpm: rpm)
        }
        .controlSize(.mini)
        .buttonStyle(.borderedProminent)
        .tint(isSelected ? .accentColor : .secondary.opacity(0.35))
        .frame(maxWidth: .infinity)
    }
}
