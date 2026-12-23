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
    case security
    var id: Self { self }
    
    var localizedTitle: String {
        switch self {
        case .open: return L("Открытые")
        case .background: return L("Фоновые")
        case .frequent: return L("Частые")
        case .security: return L("Безопасность")
        }
    }
}


struct CompactMenuPopoverView: View {
    @EnvironmentObject var monitor: MonitorStore
    @ObservedObject private var audioManager = AudioDeviceManager.shared
    @ObservedObject private var screenRecorder = ScreenRecorder.shared
    @ObservedObject private var securityScanner = SecurityScanner.shared
    @State private var ai = LocalAIService.shared
    @State private var aiAuditResult: String?
    @State private var isRunningAIAudit = false
    @State private var monitorAIResult: String?
    @State private var isRunningMonitorAI = false
    @AppStorage("macinfo_window_audio_opt") private var windowAudioRaw: String = ScreenAudioOption.systemOnly.rawValue
    @StateObject private var updater = AppUpdateChecker.shared
    @Environment(\.openWindow) private var openWindow
    
    @State private var tab: MenuPopoverTab = .monitor
    @State private var appsFilter: MenuAppsFilter = .open
    @State private var showQuarantineList = false
    @State private var showWhitelist = false
    @State private var manualFan = false
    @State private var targetRPM: Double = 1000
    @State private var fanTargets: [Int: Double] = [:]
    @State private var selectedFanIndex: Int? = nil
    @State private var showQuickCalc: Bool = false
    @State private var quickCalcInput: String = ""
    @State private var quickCalcCopied: Bool = false
    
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
        .onAppear {
            LocalAIChatWindowController.shared.metricsProvider = { currentMacTelemetrySummary() }
            monitor.reloadApplications()
            if let current = monitor.snapshot.fans.first?.current, current >= 1000 {
                targetRPM = current
            }
        }
        .onChange(of: tab) { oldValue, next in
            if next == .apps { monitor.reloadApplications() }
            if next == .audio {
                if let u = audioManager.lastRecordingURL, !FileManager.default.fileExists(atPath: u.path) {
                    audioManager.lastRecordingURL = nil
                }
                if let u = audioManager.lastVideoURL, !FileManager.default.fileExists(atPath: u.path) {
                    audioManager.lastVideoURL = nil
                }
                if let u = audioManager.lastScreenshotURL, !FileManager.default.fileExists(atPath: u.path) {
                    audioManager.lastScreenshotURL = nil
                }
                if let u = audioManager.latestMediaURL, !FileManager.default.fileExists(atPath: u.path) {
                    audioManager.latestMediaURL = nil
                }
                audioManager.updateVolumeFromSystem(isInput: true)
                audioManager.activateInputTab()
                Task { await screenRecorder.refreshWindows() }
            } else if oldValue == .audio && !audioManager.isRecording && !audioManager.isRecordingVideo && !audioManager.isRecordingScreen {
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
            
            
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        Task {
                            isRunningMonitorAI = true
                            defer { isRunningMonitorAI = false }
                            let snap = monitor.snapshot
                            let cpuStr = snap.cpu.usage.map { "\(Int($0.rounded()))%" } ?? "—"
                            let cpuTempStr = snap.cpuTemperature.map { "\(Int($0.rounded()))°C" } ?? "—"
                            let gpuStr = snap.gpu.map { "\(Int($0.rounded()))%" } ?? "—"
                            let ramUsed = Fmt.bytes(snap.memory.used)
                            let ramTotal = Fmt.bytes(snap.memory.total)
                            let fanStr = snap.fans.first.map { "\(Int($0.current.rounded())) rpm" } ?? "—"
                            let activeApps = monitor.runningApps.filter { $0.activationPolicy == .regular }.prefix(8).map { $0.localizedName ?? "App" }.joined(separator: ", ")
                            let telemetry = "CPU: \(cpuStr), Температура: \(cpuTempStr), GPU: \(gpuStr), RAM: \(ramUsed)/\(ramTotal), Fan: \(fanStr), Приложения: \(activeApps)"
                            let prompt = "Ты системный инженер macOS. Оцени нагрузку Mac по телеметрии и дай 1-2 совета."
                            do {
                                monitorAIResult = try await ai.ask(systemPrompt: prompt, userContent: telemetry)
                            } catch {
                                monitorAIResult = "Ошибка AI: \(error.localizedDescription)"
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isRunningMonitorAI {
                                ProgressView().controlSize(.mini)
                                Text(L("Анализ нагрузки…"))
                            } else {
                                Image(systemName: "waveform.path.ecg")
                                Text(L("AI-диагностика нагрузки"))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRunningMonitorAI || ai.installedModels.isEmpty)
                    
                    Button {
                        LocalAIChatWindowController.shared.metricsProvider = { currentMacTelemetrySummary() }
                        LocalAIChatWindowController.shared.show(attachMetrics: false)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bubble.left.and.text.bubble.right.fill")
                            Text(L("Чат"))
                        }
                        .padding(.horizontal, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(ai.installedModels.isEmpty)
                    .help(L("Чат с Colibri AI"))
                    
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showQuickCalc.toggle()
                        }
                    } label: {
                        Image(systemName: "function")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(showQuickCalc ? .accentColor : nil)
                    .controlSize(.small)
                    .fixedSize()
                    .help(L("Быстрый калькулятор (Numlex)"))
                    .contextMenu {
                        Button {
                            let draft = quickCalcInput
                            NSApp.keyWindow?.close()
                            NumlexCalculatorWindowController.shared.show(initialText: draft)
                        } label: {
                            Label(L("Открыть окно калькулятора"), systemImage: "macwindow")
                        }
                    }

                    Button {
                        NSApp.keyWindow?.close()
                        WindowifyWindowController.shared.show()
                    } label: {
                        Image(systemName: "macwindow.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help(L("Оформление скриншотов (Windowify)"))
                    
                    if monitorAIResult != nil {
                        Button { monitorAIResult = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                
                if showQuickCalc {
                    let calcAnswer = NumlexCalculatorService.shared.evaluate(quickCalcInput)
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "function")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                        
                        TextField(L("120 € in $, 256 GB in GiB, 15% of 4800…"), text: $quickCalcInput, axis: .vertical)
                            .lineLimit(1...5)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .onSubmit {
                                if let ans = calcAnswer {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(ans, forType: .string)
                                    quickCalcCopied = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { quickCalcCopied = false }
                                }
                            }
                        
                        if let ans = calcAnswer {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(ans, forType: .string)
                                quickCalcCopied = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { quickCalcCopied = false }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("= \(ans)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    Image(systemName: quickCalcCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9))
                                }
                                .foregroundStyle(quickCalcCopied ? .green : .accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill((quickCalcCopied ? Color.green : Color.accentColor).opacity(0.14)))
                            }
                            .buttonStyle(.plain)
                            .help(L("Нажмите, чтобы скопировать результат"))
                        } else if !quickCalcInput.isEmpty {
                            Button { quickCalcInput = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        
                        Button {
                            let draft = quickCalcInput
                            NSApp.keyWindow?.close()
                            NumlexCalculatorWindowController.shared.show(initialText: draft)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(L("Открыть окно калькулятора"))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
                
                if let mResult = monitorAIResult {
                    ScrollView {
                        Text(LocalizedStringKey(mResult))
                            .font(.system(size: 11))
                            .foregroundStyle(.primary.opacity(0.9))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 75, maxHeight: 130)
                    .padding(8)
                    .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
    
    private func currentMacTelemetrySummary() -> String {
        let s = monitor.snapshot
        let cpu = s.cpu.usage.map { "\(Int($0.rounded()))%" } ?? "—"
        let temp = s.cpuTemperature.map { "\(Int($0.rounded()))°C" } ?? "—"
        let gpu = s.gpu.map { "\(Int($0.rounded()))%" } ?? "—"
        let apps = monitor.runningApps.filter { $0.activationPolicy == .regular }.prefix(8).map { $0.localizedName ?? "App" }.joined(separator: ", ")
        return "CPU: \(cpu), Temp: \(temp), GPU: \(gpu), RAM: \(Fmt.bytes(s.memory.used))/\(Fmt.bytes(s.memory.total)), Apps: \(apps)"
    }
    
    private var appsTab: some View {
        let filtered = filteredApps
        let regularCount = monitor.runningApps.filter { $0.activationPolicy == .regular }.count
        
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
                miniStat(title: L("Процессы"), value: "\(monitor.runningApps.count)")
                miniStat(title: "CPU", value: monitor.snapshot.cpu.usage.map { "\(Int($0.rounded()))%" } ?? "—")
                miniStat(title: "RAM", value: Fmt.bytes(monitor.snapshot.memory.used))
            }
            
            ScrollView {
                LazyVStack(spacing: 6) {
                    if appsFilter == .security {
                        HStack(spacing: 5) {
                            Button {
                                showQuarantineList = false
                                showWhitelist = false
                                securityScanner.startScan()
                            } label: {
                                HStack(spacing: 4) {
                                    if securityScanner.isScanning {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "shield.lefthalf.filled")
                                    }
                                    Text(securityScanner.isScanning ? L("Проверка…") : L("Проверить"))
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(securityScanner.isScanning)
                            
                            Button {
                                securityScanner.reloadQuarantine()
                                showWhitelist = false
                                showQuarantineList.toggle()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "lock.shield")
                                    Text("\(L("Карантин")) (\(securityScanner.quarantinedItems.count))")
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            
                            Button {
                                showQuarantineList = false
                                showWhitelist.toggle()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "checkmark.shield")
                                    Text("\(L("Белый список")) (\(securityScanner.whitelistedPaths.count))")
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            
                            Spacer(minLength: 0)
                        }
                        
                        // Панель локального AI-аудита безопасности
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Button {
                                    Task {
                                        isRunningAIAudit = true
                                        defer { isRunningAIAudit = false }
                                        let report = securityScanner.buildAIReportSummary()
                                        let prompt = "Ты эксперт по безопасности macOS. Кратко и по делу оцени отчёт сканера безопасности (Gatekeeper, угрозы, карантин). Укажи, есть ли реальные риски и что безопасно оставить или удалить. Отвечай, без лишней воды."
                                        do {
                                            let reply = try await ai.ask(systemPrompt: prompt, userContent: report)
                                            aiAuditResult = reply.isEmpty ? "Модель вернула пустой ответ." : reply
                                        } catch {
                                            aiAuditResult = "Ошибка AI: \(error.localizedDescription)"
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        if isRunningAIAudit {
                                            ProgressView().controlSize(.mini)
                                            Text(ai.status == .starting ? L("Запуск AI…") : L("AI-анализ…"))
                                        } else if ai.isBusy {
                                            Image(systemName: "hourglass")
                                            Text(L("AI занят…"))
                                        } else {
                                            Image(systemName: "sparkles")
                                            Text(L("AI-аудит отчёта"))
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isRunningAIAudit || securityScanner.isScanning || ai.installedModels.isEmpty)
                                
                                if aiAuditResult != nil {
                                    Button {
                                        aiAuditResult = nil
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            
                            if ai.installedModels.isEmpty {
                                Text(L("Скачайте модель в Настройках → Локальный AI (Colibri)"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            
                            if let result = aiAuditResult {
                                Text(LocalizedStringKey(result))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .textSelection(.enabled)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(Color.accentColor.opacity(0.25), lineWidth: 1)
                                    )
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2)
                        
                        if showWhitelist {
                            HStack {
                                Text(L("Доверенные объекты"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !securityScanner.whitelistedPaths.isEmpty {
                                    Button(L("Очистить всё")) {
                                        securityScanner.resetWhitelist()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.top, 2)
                            
                            if securityScanner.whitelistedPaths.isEmpty {
                                Text(L("Белый список пуст"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(securityScanner.whitelistedPaths, id: \.self) { path in
                                    HStack(spacing: 8) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                            .resizable()
                                            .frame(width: 18, height: 18)
                                        
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                                                .font(.system(size: 12, weight: .medium))
                                                .lineLimit(1)
                                            Text(path)
                                                .font(.system(size: 9))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        
                                        Spacer()
                                        
                                        Button(L("Убрать")) {
                                            securityScanner.removeFromWhitelist(path)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    .padding(.horizontal, 9)
                                }
                            }
                        } else
                        
                        if showQuarantineList {
                            HStack {
                                Text(L("Изолированные файлы"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(L("Открыть папку")) {
                                    securityScanner.openQuarantineFolder()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundStyle(Color.accentColor)
                            }
                            .padding(.horizontal, 9)
                            .padding(.top, 2)
                            
                            if securityScanner.quarantinedItems.isEmpty {
                                Text(L("Карантин пуст"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(securityScanner.quarantinedItems) { qItem in
                                    HStack(spacing: 8) {
                                        Image(systemName: "lock.doc")
                                            .font(.system(size: 14))
                                            .foregroundStyle(.orange)
                                            .frame(width: 20, height: 20)
                                        
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(qItem.originalName)
                                                .font(.system(size: 12, weight: .medium))
                                                .lineLimit(1)
                                            Text(qItem.originalPath)
                                                .font(.system(size: 9))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        
                                        Spacer()
                                        
                                        Button(L("Восстановить")) {
                                            securityScanner.restoreFromQuarantine(qItem)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        
                                        Button(role: .destructive) {
                                            securityScanner.deleteFromQuarantine(qItem)
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    .padding(.horizontal, 9)
                                }
                            }
                        } else
                        
                        if securityScanner.findings.isEmpty {
                            Text(securityScanner.hasScanned ? L("Угроз и проблем подписи не найдено") : L("Нажмите «Проверить» для аудита программ, карантина и автозагрузки"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(securityScanner.findings) { item in
                                securityFindingRow(item)
                            }
                        }
                    } else if appsFilter == .frequent {
                        ForEach(monitor.frequentApps.prefix(24)) { item in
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
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { monitor.reloadApplications() }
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
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { monitor.reloadApplications() }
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
            
            let screenTimer = String(
                format: "%02d:%02d",
                Int(audioManager.screenRecordingDuration) / 60,
                Int(audioManager.screenRecordingDuration) % 60
            )
            let idleBlue = Color(red: 0.22, green: 0.44, blue: 0.72)
            let activeRed = Color(red: 0.72, green: 0.24, blue: 0.24)
            
            HStack(spacing: 6) {
                Button {
                    audioManager.toggleRecording()
                } label: {
                    Label(
                        audioManager.isRecording ? audioTimer : L("Звук"),
                        systemImage: audioManager.isRecording ? "stop.circle.fill" : "mic.circle"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(audioManager.isRecording ? activeRed : idleBlue)
                
                if audioManager.isRecordingVideo {
                    Button {
                        audioManager.toggleVideoRecording()
                    } label: {
                        Label(videoTimer, systemImage: "stop.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(activeRed)
                } else {
                    Menu {
                        Button {
                            audioManager.toggleVideoRecording()
                        } label: {
                            Label(L("Видео"), systemImage: "video.circle")
                        }
                        Divider()
                        Button {
                            AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 3) {
                                audioManager.toggleVideoRecording()
                            }
                        } label: {
                            Label { Text(L("Запись с камеры (3 сек)")) } icon: { Image(systemName: "timer") }
                        }
                        Button {
                            AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 5) {
                                audioManager.toggleVideoRecording()
                            }
                        } label: {
                            Label { Text(L("Запись с камеры (5 сек)")) } icon: { Image(systemName: "timer") }
                        }
                        Divider()
                        if let lastVid = audioManager.lastVideoURL, FileManager.default.fileExists(atPath: lastVid.path) {
                            Button { VideoEditorController.shared.openEditor(for: lastVid) } label: {
                                Label { Text(L("Редактировать последнее видео")) } icon: { Image(systemName: "scissors") }
                            }
                        }
                        Button { AppDelegate.closeMenuBarExtra(); VideoEditorController.shared.openFromFilePanel() } label: {
                            Label { Text(L("Открыть видео в редакторе…")) } icon: { Image(systemName: "film.stack") }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "video.circle")
                            Text(L("Видео"))
                                .lineLimit(1)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(idleBlue, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
                
                if audioManager.isRecordingScreen {
                    Button {
                        audioManager.stopScreenRecording()
                    } label: {
                        Label(screenTimer, systemImage: "stop.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(activeRed)
                } else {
                    let screenAudio = ScreenAudioOption(rawValue: windowAudioRaw) ?? .systemOnly
                    Menu {
                        Button {
                            windowAudioRaw = ScreenAudioOption.none.rawValue
                        } label: {
                            Text((screenAudio == .none ? "✓ " : "    ") + L("Без звука"))
                        }
                        Button {
                            windowAudioRaw = ScreenAudioOption.systemOnly.rawValue
                        } label: {
                            Text((screenAudio == .systemOnly ? "✓ " : "    ") + L("Системный звук"))
                        }
                        Button {
                            windowAudioRaw = ScreenAudioOption.systemAndMic.rawValue
                        } label: {
                            Text((screenAudio == .systemAndMic ? "✓ " : "    ") + L("Системный звук + микрофон"))
                        }
                        
                        Divider()
                        
                        Button {
                            AppDelegate.closeMenuBarExtra(); audioManager.startScreenRecording(mode: .fullScreen, audio: screenAudio)
                        } label: {
                            Label(L("Весь экран"), systemImage: "macwindow.on.rectangle")
                        }
                        Button {
                            AppDelegate.closeMenuBarExtra(); audioManager.startScreenRecording(mode: .fullScreenCamera, audio: screenAudio)
                        } label: {
                            Label(L("Весь экран + камера"), systemImage: "person.crop.circle.fill")
                        }
                        Button {
                            AppDelegate.closeMenuBarExtra(); audioManager.startScreenRecording(mode: .selection, audio: screenAudio)
                        } label: {
                            Label(L("Выбранная область"), systemImage: "rectangle.dashed")
                        }
                        Button {
                            AppDelegate.closeMenuBarExtra(); audioManager.startScreenRecording(mode: .window, audio: screenAudio)
                        } label: {
                            Label(L("Окно"), systemImage: "macwindow")
                        }
                        Divider()
                        Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 3) { AppDelegate.closeMenuBarExtra(); audioManager.startScreenRecording(mode: .fullScreen, audio: screenAudio) } } label: {
                            Label { Text(L("Весь экран (3 сек)")) } icon: { Image(systemName: "timer") }
                        }
                        Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 5) { AppDelegate.closeMenuBarExtra(); audioManager.startScreenRecording(mode: .fullScreen, audio: screenAudio) } } label: {
                            Label { Text(L("Весь экран (5 сек)")) } icon: { Image(systemName: "timer") }
                        }
                        Divider()
                        Button {
                            audioManager.recordScreenAsGIF = true
                            AppDelegate.closeMenuBarExtra(); audioManager.startScreenRecording(mode: .selection, audio: .none)
                        } label: {
                            Label { Text(L("Записать GIF (область)")) } icon: { Image(systemName: "sparkles.rectangle.stack") }
                        }
                        Divider()
                        if let lastVid = audioManager.lastVideoURL, FileManager.default.fileExists(atPath: lastVid.path) {
                            Button { VideoEditorController.shared.openEditor(for: lastVid) } label: {
                                Label { Text(L("Редактировать последнее видео")) } icon: { Image(systemName: "scissors") }
                            }
                        }
                        Button { AppDelegate.closeMenuBarExtra(); VideoEditorController.shared.openFromFilePanel() } label: {
                            Label { Text(L("Открыть видео в редакторе…")) } icon: { Image(systemName: "film.stack") }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "record.circle")
                            Text(L("Экран"))
                                .lineLimit(1)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(idleBlue, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                }
                
                Menu {
                    Button {
                        AppDelegate.closeMenuBarExtra(); audioManager.takeScreenshot(mode: .fullScreen)
                    } label: {
                        Label(L("Весь экран"), systemImage: "macwindow.on.rectangle")
                    }
                    Button {
                        AppDelegate.closeMenuBarExtra(); audioManager.takeScreenshot(mode: .selection)
                    } label: {
                        Label(L("Выбранная область"), systemImage: "rectangle.dashed")
                    }
                    Button {
                        AppDelegate.closeMenuBarExtra(); audioManager.takeScreenshot(mode: .window)
                    } label: {
                        Label(L("Окно"), systemImage: "macwindow")
                    }
                    Divider()
                    Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 3) { AppDelegate.closeMenuBarExtra(); audioManager.takeScreenshot(mode: .fullScreen) } } label: {
                        Label { Text(L("Весь экран (3 сек)")) } icon: { Image(systemName: "timer") }
                    }
                    Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 5) { AppDelegate.closeMenuBarExtra(); audioManager.takeScreenshot(mode: .fullScreen) } } label: {
                        Label { Text(L("Весь экран (5 сек)")) } icon: { Image(systemName: "timer") }
                    }
                    Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 5) { AppDelegate.closeMenuBarExtra(); audioManager.takeScreenshot(mode: .selection) } } label: {
                        Label { Text(L("Выбранная область (5 сек)")) } icon: { Image(systemName: "crop") }
                    }
                    Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.scheduleDelayedScreenshot(seconds: 5) { AppDelegate.closeMenuBarExtra(); audioManager.takeScreenshot(mode: .window) } } label: {
                        Label { Text(L("Окно (5 сек)")) } icon: { Image(systemName: "macwindow") }
                    }
                    Divider()
                    Button { AppDelegate.closeMenuBarExtra(); ScreenDrawOverlayController.shared.toggle() } label: {
                        Label { Text(L("Рисовать на экране")) } icon: { Image(systemName: "pencil.tip.crop.circle") }
                    }
                    if let lastShot = audioManager.lastScreenshotURL, FileManager.default.fileExists(atPath: lastShot.path) {
                        Divider()
                        Button { ScreenshotEditorController.shared.openEditor(for: lastShot) } label: {
                            Label { Text(L("Редактировать последний снимок")) } icon: { Image(systemName: "pencil.and.outline") }
                        }
                    }
                    Divider()
                    Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.openClipboardImage() } label: {
                        Label { Text(L("Вставить из буфера в редактор")) } icon: { Image(systemName: "doc.on.clipboard") }
                    }
                    Button { AppDelegate.closeMenuBarExtra(); ScreenshotEditorController.shared.openFromFilePanel() } label: {
                        Label { Text(L("Открыть фото в редакторе…")) } icon: { Image(systemName: "photo.badge.plus") }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "camera.viewfinder")
                        Text(L("Снимок"))
                            .lineLimit(1)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(idleBlue, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
            }
            .controlSize(.small)
            
            HStack(spacing: 5) {
                Button {
                    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/MacInfo", isDirectory: true)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    if let url = audioManager.lastRecordingURL, FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        audioManager.lastRecordingURL = nil
                        NSWorkspace.shared.open(folder)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                        Text(audioManager.lastRecordingURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.lastPathComponent : nil } ?? L("Музыка"))
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                
                Button {
                    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MacInfo", isDirectory: true)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    if let url = audioManager.lastVideoURL, FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        audioManager.lastVideoURL = nil
                        NSWorkspace.shared.open(folder)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                        Text(audioManager.lastVideoURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.lastPathComponent : nil } ?? L("Фильмы"))
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                
                Button {
                    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/MacInfo", isDirectory: true)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    if let url = audioManager.lastScreenshotURL, FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        audioManager.lastScreenshotURL = nil
                        NSWorkspace.shared.open(folder)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                        Text(audioManager.lastScreenshotURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.lastPathComponent : nil } ?? L("Изображения"))
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.mini)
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
    
    @ViewBuilder
    private func securityFindingRow(_ item: SecurityFinding) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 20, height: 20)
            
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if let arch = item.arch {
                        Text(arch)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                Text(
                    item.kind == .brokenSignature ? L("Повреждённая подпись") :
                        item.kind == .quarantined ? L("Карантин Gatekeeper") :
                        item.kind == .unsignedApp ? L("Без подписи") :
                        item.kind == .suspiciousLaunchAgent ? L("Подозрительный автозапуск") :
                        L("Скрытый исполняемый файл")
                )
                .font(.system(size: 10))
                .foregroundStyle(item.kind == .brokenSignature || item.kind == .hiddenExecutable ? .red : .orange)
                .lineLimit(1)
            }
            
            Spacer()
            
            Menu {
                if item.kind.isHealCandidate {
                    Button { securityScanner.heal(item) } label: {
                        Label { Text(L("Лечить (снять карантин и подписать)")) } icon: { Image(systemName: "wand.and.stars") }
                    }
                    Button { securityScanner.unquarantineOnly(item) } label: {
                        Label { Text(L("Снять только карантин")) } icon: { Image(systemName: "lock.open") }
                    }
                    Divider()
                }
                Button { securityScanner.revealInFinder(item) } label: {
                    Label { Text(L("Показать в Finder")) } icon: { Image(systemName: "folder") }
                }
                Button { securityScanner.moveToQuarantine(item) } label: {
                    Label { Text(L("В карантин")) } icon: { Image(systemName: "lock.shield") }
                }
                Button(role: .destructive) { securityScanner.moveToTrash(item) } label: {
                    Label { Text(L("В Корзину")) } icon: { Image(systemName: "trash") }
                }
                Divider()
                Button { securityScanner.trust(item) } label: {
                    Label { Text(L("Доверять")) } icon: { Image(systemName: "checkmark.shield") }
                }
            } label: {
                Text(L("Действие"))
            }
            .menuStyle(.borderedButton)
            .controlSize(.mini)
        }
        .padding(.horizontal, 9)
    }
    
    private var filteredApps: [NSRunningApplication] {
        let myBundle = Bundle.main.bundleIdentifier
        return monitor.runningApps.filter { app in
            guard app.bundleIdentifier != myBundle else { return false }
            switch appsFilter {
            case .open:
                return app.activationPolicy == .regular
            case .background:
                return app.activationPolicy == .accessory
            case .frequent, .security:
                return false
            }
        }
    }
    
    private var uptimeText: String {
        let totalMinutes = Int(ProcessInfo.processInfo.systemUptime) / 60
        return "\(totalMinutes / 60) \(L("ч")) \(totalMinutes % 60) \(L("мин"))"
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
