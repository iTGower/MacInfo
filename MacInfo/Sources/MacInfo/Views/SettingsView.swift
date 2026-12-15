import SwiftUI
import AppKit
import ServiceManagement

struct SettingsView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("language") private var language = L10n.defaultLanguage
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("startMinimized") private var startMinimized = false
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true
    @StateObject private var updater = AppUpdateChecker.shared
    @StateObject private var hotkeys = HotkeyManager.shared
    @StateObject private var securityScanner = SecurityScanner.shared
    @AppStorage("macinfo_sec_show_dev_certs") private var showDevCerts = false
    @AppStorage("macinfo_sec_codesign_identity") private var codesignIdentity = "Ad-Hoc (-)"
    @AppStorage("macinfo_sec_notary_profile") private var notaryProfile = "" 
    @AppStorage("menuMetrics") private var menuMetrics = MenuBarConfiguration.defaultEncoded
    @State private var launchAtLogin = false
    
    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Карточка с иконкой и версией
                settingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            Image(nsImage: appIcon)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("MacInfo")
                                    .font(.system(size: 20, weight: .semibold))
                                Text(L("Версия \(AppInfo.version)"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.primary.opacity(0.45))
                            }
                            Spacer()

                            Button {
                                updater.checkNow()
                            } label: {
                                HStack(spacing: 6) {
                                    if case .checking = updater.state {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                    }
                                    Text(L("Проверить обновления"))
                                }
                            }
                            .controlSize(.small)
                            .disabled(updater.state == .checking)
                        }

                        UpdateStatusBanner(updater: updater)
                    }
                }
                
                // Секция: Мониторинг
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Мониторинг"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.45))
                        .padding(.leading, 8)
                    
                    settingsCard {
                        VStack(spacing: 14) {
                            HStack {
                                Text(L("Обновление показателей"))
                                Spacer()
                                Picker("", selection: $monitor.interval) {
                                    Text(L("Каждую секунду")).tag(1.0)
                                    Text(L("Каждые 2 секунды")).tag(2.0)
                                    Text(L("Каждые 5 секунд")).tag(5.0)
                                    Text(L("Каждые 10 секунд")).tag(10.0)
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                            
                            Toggle(L("Показывать строку меню"), isOn: $showMenuBar)
                                .onChange(of: showMenuBar) { _, isShown in
                                    if !isShown { startMinimized = false }
                                }
                            
                            MenuMetricPicker(encoded: $menuMetrics)
                            
                            Toggle(L("Приостановить мониторинг"), isOn: $monitor.paused)
                            
                            Toggle(L("Запускать при входе в систему"), isOn: $launchAtLogin)
                                .onChange(of: launchAtLogin) { _, enabled in
                                    setLaunchAtLogin(enabled)
                                }
                            
                            Toggle(L("Запускать свёрнутым в строку меню"), isOn: $startMinimized)
                                .disabled(!showMenuBar)

                            Toggle(L("Автоматически проверять обновления"), isOn: $autoCheckUpdates)
                        }
                        .toggleStyle(LeadingLabelSwitchStyle())
                    }
                }
                
                // Секция: Язык и оформление
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Язык и оформление"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.45))
                        .padding(.leading, 8)
                    
                    settingsCard {
                        VStack(spacing: 14) {
                            HStack {
                                Text(L("Язык приложения"))
                                Spacer()
                                Picker("", selection: $language) {
                                    ForEach(AppLanguage.allCases) { item in
                                        Text(item.nativeName).tag(item.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                            
                            HStack {
                                Text(L("Тема"))
                                Spacer()
                                Picker("", selection: $appearance) {
                                    Text(L("Тёмная")).tag("dark")
                                    Text(L("Светлая")).tag("light")
                                    Text(L("Системная")).tag("system")
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                        }
                    }
                }

                // Секция: Подпись и безопасность (SentineliTG)
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Подпись и безопасность"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.45))
                        .padding(.horizontal, 8)

                    settingsCard {
                        VStack(spacing: 12) {
                            Toggle(L("Показывать сертификаты Apple Development"), isOn: $showDevCerts)
                                .toggleStyle(.switch)
                                .onChange(of: showDevCerts) { _, _ in
                                    securityScanner.reloadIdentities()
                                }

                            HStack {
                                Text(L("Сертификат подписи"))
                                Spacer()
                                Picker("", selection: $codesignIdentity) {
                                    ForEach(securityScanner.availableIdentities, id: \.self) { id in
                                        Text(id).tag(id)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 240)
                                .onAppear { securityScanner.reloadIdentities() }
                            }

                            HStack {
                                Text(L("Профиль нотаризации"))
                                Spacer()
                                TextField("notarytool profile", text: $notaryProfile)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 200)
                            }

                            Divider()

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Gatekeeper")
                                    Text(securityScanner.isGatekeeperEnabled ? L("Gatekeeper включён") : L("Gatekeeper отключён"))
                                        .font(.caption)
                                        .foregroundStyle(securityScanner.isGatekeeperEnabled ? Color.secondary : Color.orange)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { securityScanner.isGatekeeperEnabled },
                                    set: { securityScanner.toggleGatekeeper(enable: $0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                            }
                        }
                    }
                }

                // Секция: Горячие клавиши
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("Горячие клавиши"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.45))
                        Spacer()
                        Button(L("Сбросить")) {
                            hotkeys.resetDefaults()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)

                    settingsCard {
                        VStack(spacing: 12) {
                            ForEach(HotkeyAction.allCases) { action in
                                HStack {
                                    Text(LocalizedStringKey(action.titleKey))
                                    Spacer()
                                    HotkeyRecorderButton(
                                        combo: hotkeys.combo(for: action),
                                        onChange: { newCombo in
                                            hotkeys.setCombo(newCombo, for: action)
                                        }
                                    )
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .containerBackground(.ultraThinMaterial, for: .window)
        .frame(width: 420, height: 840)
        .background(WindowTitle(title: "\(L("Настройки")) — MacInfo"))
        .onAppear {
            syncLaunchAtLoginState()
            if !showMenuBar { startMinimized = false }
            
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue != "main" && window.level == .normal {
                    window.isOpaque = false
                    window.backgroundColor = .clear
                    window.titlebarAppearsTransparent = true
                }
            }
        }
    }
    
    @ViewBuilder
    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    
    private func syncLaunchAtLoginState() {
        let status = SMAppService.mainApp.status
        if status == .enabled || status == .requiresApproval {
            launchAtLogin = true
        } else {
            launchAtLogin = isLoginItemPresentViaAppleScript()
        }
    }
    
    private func setLaunchAtLogin(_ enabled: Bool) {
        let status = SMAppService.mainApp.status
        let isSMRegistered = (status == .enabled || status == .requiresApproval)
        
        do {
            if enabled {
                if !isSMRegistered {
                    try SMAppService.mainApp.register()
                }
            } else {
                if isSMRegistered {
                    try SMAppService.mainApp.unregister()
                }
                removeLoginItemViaAppleScript()
            }
        } catch {
            if enabled {
                addLoginItemViaAppleScript()
            } else {
                removeLoginItemViaAppleScript()
            }
        }
        syncLaunchAtLoginState()
    }
    
    private func isLoginItemPresentViaAppleScript() -> Bool {
        let script = "tell application \"System Events\" to get the name of every login item"
        guard let appleScript = NSAppleScript(source: script) else { return false }
        var error: NSDictionary?
        let result = appleScript.executeAndReturnError(&error)
        let count = result.numberOfItems
        guard count > 0 else { return false }
        for i in 1...count {
            if result.atIndex(i)?.stringValue == "MacInfo" {
                return true
            }
        }
        return false
    }
    
    private func addLoginItemViaAppleScript() {
        let appPath = Bundle.main.bundleURL.path
        let script = "tell application \"System Events\" to make login item at end with properties {name:\"MacInfo\", path:\"\(appPath)\", hidden:false}"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }
    
    private func removeLoginItemViaAppleScript() {
        let script = "tell application \"System Events\" to delete login item \"MacInfo\""
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }
}

struct MenuMonitorView: View {
    @StateObject private var fanControl = FanControlStore.shared
    @EnvironmentObject private var monitor: MonitorStore
    @Environment(\.openWindow) private var openWindow
    @AppStorage("monitorPanels") private var encoded = MonitorConfiguration.defaultEncoded
    @AppStorage("menuMetrics") private var menuMetrics = MenuBarConfiguration.defaultEncoded
    @State private var contentHeight: CGFloat = 300
    
    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }
    
    private var orderedPanels: [MonitorPanel] {
        MonitorConfiguration(encoded: encoded).ordered(prioritizing: menuMetrics)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                Text("MacInfo")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { monitor.paused.toggle() } label: {
                    Image(systemName: monitor.paused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.plain)
                .help(L("Приостановить или продолжить мониторинг"))
            }
            
            ScrollView {
                            VStack(spacing: 12) {
                                ForEach(orderedPanels) {
                                    MonitorPanelView(panel: $0)
                                }
                            }
                            .id(menuMetrics)
                            .background(
                                GeometryReader { geo in
                                    Color.clear
                                        .onAppear { contentHeight = geo.size.height }
                                        .onChange(of: geo.size.height) { _, newHeight in
                                            contentHeight = newHeight
                                        }
                                }
                            )
                        }
                        .frame(height: min(max(contentHeight, 100), 385))

                        if !monitor.snapshot.fans.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(L("Охлаждение"), systemImage: "fanblades")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if let fan = monitor.snapshot.fans.first {
                                        Text("\(Int(fan.current)) RPM")
                                            .font(.system(size: 11, weight: .medium, design: .rounded))
                                            .foregroundStyle(.primary.opacity(0.45))
                                            .monospacedDigit()
                                    }
                                }

                                HStack(spacing: 6) {
                                    menuCoolingButton(
                                        title: L("Авто"),
                                        isActive: fanControl.controlMode == .auto
                                    ) {
                                        fanControl.activePreset = nil
                                        fanControl.controlMode = .auto
                                        let temp = monitor.snapshot.cpuTemperature ?? 45.0
                                        fanControl.sync(fans: monitor.snapshot.fans, maxTemp: temp, forceAutoReset: true)
                                    }

                                    ForEach(FanCurvePreset.allCases) { preset in
                                        menuCoolingButton(
                                            title: preset.title,
                                            isActive: fanControl.controlMode == .curve && fanControl.activePreset == preset
                                        ) {
                                            let temp = monitor.snapshot.cpuTemperature ?? 45.0
                                            fanControl.applyPreset(preset, fans: monitor.snapshot.fans, maxTemp: temp)
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        HStack {
                            Button(L("Открыть MacInfo")) {
                                AppDelegate.closeMenuBarExtra()
                                NSApp.setActivationPolicy(.regular)
                                openWindow(id: "main")
                                NSApp.activate(ignoringOtherApps: true)
                            }
                            Spacer()
                            Button { NSApp.terminate(nil) } label: {
                                Image(systemName: "power")
                            }
                            .help(L("Завершить MacInfo"))
                        }
                        .controlSize(.small)
                        .padding(.top, 2)
                    }
                    .padding(14)
                    .frame(width: 350)
                    .frame(minHeight: 550, idealHeight: 600)
                    .task { monitor.start() }
                }

                private func menuCoolingButton(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
                    Button(action: action) {
                        Text(title)
                            .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                isActive ? Palette.blue.opacity(0.22) : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .foregroundStyle(isActive ? Palette.blue : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            private struct LeadingLabelSwitchStyle: ToggleStyle {
                func makeBody(configuration: Configuration) -> some View {
                    HStack {
                        configuration.label
                        Spacer()
                        Toggle("", isOn: configuration.$isOn)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }
            }

struct UpdateStatusBanner: View {
    @ObservedObject var updater: AppUpdateChecker

    var body: some View {
        switch updater.state {
        case .idle, .checking:
            EmptyView()
        case .upToDate:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(L("Установлена последняя версия"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        case let .updateAvailable(version, downloadURL, pageURL):
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.green)
                Text(String(format: L("Доступна новая версия %@"), version))
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button(L("Скачать .dmg")) {
                    NSWorkspace.shared.open(downloadURL)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)

                Button(L("Релиз")) {
                    NSWorkspace.shared.open(pageURL)
                }
                .controlSize(.small)
            }
        case .failed:
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(L("Не удалось проверить обновления"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }
}


struct HotkeyRecorderButton: View {
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if isRecording {
                    stopCapture()
                } else {
                    startCapture()
                }
            } label: {
                Text(isRecording ? L("Нажмите клавиши…") : (combo?.displayString ?? L("Не назначено")))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isRecording ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)

            if combo != nil && !isRecording {
                Button {
                    onChange(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .onDisappear { stopCapture() }
    }

    private func startCapture() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape отменяет
                stopCapture()
                return nil
            }
            let mods = KeyCombo.carbonModifiers(from: event.modifierFlags)
            guard mods != 0 else { return nil }
            let newCombo = KeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods)
            onChange(newCombo)
            stopCapture()
            return nil
        }
    }

    private func stopCapture() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }
}
