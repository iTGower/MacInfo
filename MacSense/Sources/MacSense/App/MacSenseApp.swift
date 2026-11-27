import SwiftUI
//import MacSenseCore

@main
struct MacSenseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = MonitorStore()
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("language") private var language = L10n.defaultLanguage
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("startMinimized") private var startMinimized = false
    @State private var didHandleInitialLaunch = false

    init() {
        if CommandLine.arguments.contains("--diagnostics") {
            Diagnostics.run()
            exit(0)
        }
        UserDefaults.standard.set([L10n.resolve(language)], forKey: "AppleLanguages")
    }

    var body: some Scene {
        WindowGroup("MacSense", id: "main") {
            ContentView()
                .environmentObject(monitor)
                .environment(\.locale, L10n.locale)
                .id(language)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .frame(minWidth: 1060, minHeight: 740)
                .task { monitor.start() }
                .onAppear {
                    hideUnusedMenus()
                    if !didHandleInitialLaunch {
                        didHandleInitialLaunch = true
                        if startMinimized && showMenuBar {
                            dismissWindow(id: "main")
                        } else {
                            NSApp.setActivationPolicy(.regular)
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    } else {
                        NSApp.setActivationPolicy(.regular)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1260, height: 850)
        .commands {
            AboutCommands()
            CommandGroup(replacing: .newItem) {}
            CommandMenu(L("Мониторинг")) {
                Button(monitor.paused ? L("Продолжить мониторинг") : L("Приостановить мониторинг")) { monitor.paused.toggle() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button(L("Обновить показатели")) { Task { await monitor.refresh() } }
                    .keyboardShortcut("r")
                Divider()
                Button(L("Экспортировать отчёт…")) { monitor.exportReport() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }
        Settings {
            SettingsView()
                .environmentObject(monitor)
                .environment(\.locale, L10n.locale)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .onChange(of: language) {
                    let resolved = L10n.resolve(language)
                    UserDefaults.standard.set([resolved], forKey: "AppleLanguages")
                    AppDelegate.confirmAndRestart(language: resolved)
                }
        }
        Window(L("О MacSense"), id: "about") {
            AboutView().environment(\.locale, L10n.locale).id(language)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        MenuBarExtra(isInserted: $showMenuBar) {
            MenuMonitorView().environmentObject(monitor).environment(\.locale, L10n.locale).id(language)
        } label: {
            MetricMenuLabel().environmentObject(monitor).id(language).task { monitor.start() }
        }
        .menuBarExtraStyle(.window)
    }

    private func hideUnusedMenus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let mainMenu = NSApp.mainMenu else { return }
            let menusToHide: Set<String> = [
                "File", "Файл", "文件", "Archivo", "Ablage",
                "Edit", "Правка", "编辑", "Edición", "Bearbeiten",
                "View", "Вид", "视图", "Ver", "Darstellung",
                "Help", "Справка", "帮助", "Ayuda", "Hilfe"
            ]
            for item in mainMenu.items where menusToHide.contains(item.title) {
                item.isHidden = true
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        let startMinimized = defaults.bool(forKey: "startMinimized")
        let showMenuBar = defaults.object(forKey: "showMenuBar") as? Bool ?? true

        if startMinimized && showMenuBar {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    static func confirmAndRestart(language: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .informational

            switch language {
            case "ru":
                alert.messageText = "Перезапустить приложение для применения языка?"
                alert.informativeText = "Чтобы обновить системные пункты меню macOS, требуется перезапуск MacSense."
                alert.addButton(withTitle: "Перезапустить")
                alert.addButton(withTitle: "Позже")
            case "zh-Hans":
                alert.messageText = "是否重新启动应用以应用语言更改？"
                alert.informativeText = "需要重新启动 MacSense 才能更新 macOS 系统菜单项。"
                alert.addButton(withTitle: "立即重启")
                alert.addButton(withTitle: "稍后")
            case "es":
                alert.messageText = "¿Reiniciar la aplicación para aplicar el idioma?"
                alert.informativeText = "Es necesario reiniciar MacSense para actualizar los menús del sistema de macOS."
                alert.addButton(withTitle: "Reiniciar")
                alert.addButton(withTitle: "Más tarde")
            case "de":
                alert.messageText = "App neu starten, um die Sprache anzuwenden?"
                alert.informativeText = "MacSense muss neu gestartet werden, um die macOS-Systemmenüs zu aktualisieren."
                alert.addButton(withTitle: "Neu starten")
                alert.addButton(withTitle: "Später")
            default:
                alert.messageText = "Restart the application to apply the language?"
                alert.informativeText = "MacSense needs to restart to update macOS system menu items."
                alert.addButton(withTitle: "Restart")
                alert.addButton(withTitle: "Later")
            }

            if alert.runModal() == .alertFirstButtonReturn {
                restartApp()
            }
        }
    }

    static func restartApp() {
        let bundleURL = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")

        if bundleURL.pathExtension == "app" {
            task.arguments = ["-c", "sleep 0.3 && open -n \"$1\"", "--", bundleURL.path]
        } else if let executableURL = Bundle.main.executableURL {
            task.arguments = ["-c", "sleep 0.3 && \"$1\" &", "--", executableURL.path]
        } else {
            return
        }

        try? task.run()
        NSApp.terminate(nil)
    }
}

enum Diagnostics {
    static func run() {
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            let reader = TelemetryReader()
            let hardware = await reader.hardware()
            _ = await reader.sample()
            try? await Task.sleep(for: .seconds(1))
            let sample = await reader.sample()
            let inventory = await StorageService().inventory()
            let result: [String: Any] = [
                "model": hardware.model, "chip": hardware.chip, "cpuCores": hardware.coreCount,
                "cpuPercent": sample.cpu.usage as Any? ?? NSNull(), "memoryTotal": sample.memory.total,
                "memoryUsed": sample.memory.used, "batteryPresent": sample.battery.present,
                "batteryPercent": sample.battery.percentage, "batteryCycles": sample.battery.cycles,
                "batteryHealth": sample.battery.health as Any? ?? NSNull(), "batteryMaxCapacity": sample.battery.maxCapacity,
                "batteryTemperature": sample.battery.temperature as Any? ?? NSNull(), "temperatureSensors": sample.temperatures.count,
                "fans": sample.fans.count, "gpuPercent": sample.gpu as Any? ?? NSNull(),
                "physicalDisks": inventory.count, "diskIODevices": sample.diskIO.map(\.id),
                "metalDevices": hardware.gpuDevices.count, "modelSerialAvailable": hardware.serial != nil,
                "volumes": sample.disks.count, "processes": sample.processes.count,
                "downloadBytesPerSecond": sample.network.download as Any? ?? NSNull()
            ]
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                print(String(decoding: data, as: UTF8.self))
            }
            semaphore.signal()
        }
        semaphore.wait()
    }
}

















