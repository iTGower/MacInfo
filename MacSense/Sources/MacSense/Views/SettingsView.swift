import SwiftUI
import AppKit
import ServiceManagement
//import MacSenseCoreimport MacSenseCore

struct SettingsView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("language") private var language = L10n.defaultLanguage
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("startMinimized") private var startMinimized = false
    @AppStorage("menuMetric") private var menuMetric = "cpu"
    @State private var launchAtLogin = false

    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }

    private var launchAtLoginTitle: String {
        switch L10n.resolve(language) {
        case "ru": return "Запускать при входе в систему"
        case "zh-Hans": return "登录时自动启动"
        case "es": return "Abrir al iniciar sesión"
        case "de": return "Bei der Anmeldung starten"
        default: return "Launch at login"
        }
    }

    private var startMinimizedTitle: String {
        switch L10n.resolve(language) {
        case "ru": return "Запускать свёрнутым в строку меню"
        case "zh-Hans": return "启动时最小化到菜单栏"
        case "es": return "Iniciar minimizado en la barra de menús"
        case "de": return "Minimiert in der Menüleiste starten"
        default: return "Start minimized to menu bar"
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MacSense").font(.system(size: 20, weight: .semibold))
                        Text(L("Версия \(AppInfo.version)")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 8)
            }
            Section(L("Мониторинг")) {
                Picker(L("Обновление показателей"), selection: $monitor.interval) {
                    Text(L("Каждую секунду")).tag(1.0)
                    Text(L("Каждые 2 секунды")).tag(2.0)
                    Text(L("Каждые 5 секунд")).tag(5.0)
                    Text(L("Каждые 10 секунд")).tag(10.0)
                }
                Toggle(L("Показывать строку меню"), isOn: $showMenuBar)
                    .onChange(of: showMenuBar) { _, isShown in
                        if !isShown { startMinimized = false }
                    }
                MenuMetricPicker(selection: $menuMetric)
                Toggle(L("Приостановить мониторинг"), isOn: $monitor.paused)
                Toggle(launchAtLoginTitle, isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        setLaunchAtLogin(enabled)
                    }
                Toggle(startMinimizedTitle, isOn: $startMinimized)
                    .disabled(!showMenuBar)
            }
            Section(L("Язык и оформление")) {
                Picker(L("Язык приложения"), selection: $language) {
                    ForEach(AppLanguage.allCases) { item in Text(item.nativeName).tag(item.rawValue) }
                }
                Picker(L("Тема"), selection: $appearance) {
                    Text(L("Тёмная")).tag("dark")
                    Text(L("Светлая")).tag("light")
                    Text(L("Системная")).tag("system")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 530)
        .background(WindowTitle(title: "\(L("Настройки")) — MacSense"))
        .onAppear {
            syncLaunchAtLoginState()
            if !showMenuBar { startMinimized = false }
        }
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
            // Фоллбэк для ad-hoc подписанных сборок при изменении cdhash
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
            if result.atIndex(i)?.stringValue == "MacSense" {
                return true
            }
        }
        return false
    }

    private func addLoginItemViaAppleScript() {
        let appPath = Bundle.main.bundleURL.path
        let script = "tell application \"System Events\" to make login item at end with properties {name:\"MacSense\", path:\"\(appPath)\", hidden:false}"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }

    private func removeLoginItemViaAppleScript() {
        let script = "tell application \"System Events\" to delete login item \"MacSense\""
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }
}

struct MenuMonitorView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @Environment(\.openWindow) private var openWindow
    @AppStorage("monitorPanels") private var encoded = MonitorConfiguration.defaultEncoded
    @AppStorage("menuMetric") private var menuMetric = "cpu"
    @State private var contentHeight: CGFloat = 300

    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }

    private var orderedPanels: [MonitorPanel] {
        var panels = MonitorConfiguration(encoded: encoded).panels
        if let index = panels.firstIndex(where: { $0.id == menuMetric }) {
            let selected = panels.remove(at: index)
            panels.insert(selected, at: 0)
        }
        return panels
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                Text("MacSense")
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
                .id(menuMetric)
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
            .frame(height: min(max(contentHeight, 100), 465))

            Divider()

            HStack {
                Button(L("Открыть MacSense")) {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power")
                }
                .help(L("Завершить MacSense"))
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 350)
        .frame(minHeight: 550, idealHeight: 600)
        .task { monitor.start() }
    }
}




