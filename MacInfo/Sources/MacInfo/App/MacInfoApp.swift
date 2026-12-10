import SwiftUI
import WidgetKit

@main
struct MacInfoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = MonitorStore()
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("language") private var language = L10n.defaultLanguage
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("menuMetrics") private var menuMetrics = MenuBarConfiguration.defaultEncoded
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
        WindowGroup("MacInfo", id: "main") {
                   ContentView()
                       .environmentObject(monitor)
                       .environment(\.locale, L10n.locale)
                       .id(language)
                       .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                       .frame(minWidth: 1060, minHeight: 740)
                       .containerBackground(.ultraThinMaterial, for: .window)
                       .task { monitor.start() }
                       .onAppear {
                           WidgetCenter.shared.reloadAllTimelines()
                           hideUnusedMenus()
                           
                           DispatchQueue.main.async {
                               for window in NSApp.windows where window.identifier?.rawValue == "main" || window.canBecomeMain {
                                   window.isOpaque = false
                                   window.backgroundColor = .clear
                               }
                           }
                           
                           if !didHandleInitialLaunch {
                               didHandleInitialLaunch = true
                               if startMinimized && showMenuBar {
                                   NSApp.setActivationPolicy(.accessory)
                                   dismissWindow(id: "main")
                               } else {
                                   NSApp.setActivationPolicy(.regular)
                                   NSApp.activate(ignoringOtherApps: true)
                               }
                           }
                       }
               }
               .windowStyle(.hiddenTitleBar)
               .windowBackgroundDragBehavior(.enabled)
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
        Window(L("О MacInfo"), id: "about") {
            AboutView().environment(\.locale, L10n.locale).id(language)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        MenuBarExtra(isInserted: $showMenuBar) {
            MenuMonitorView().environmentObject(monitor).environment(\.locale, L10n.locale).id(language)
        } label: {
            MetricMenuLabel(encodedMetrics: menuMetrics)
                .environmentObject(monitor)
                .id("\(language)-\(menuMetrics)")
                .task { monitor.start() }
        }
        .menuBarExtraStyle(.window)
    }
    
    private func hideUnusedMenus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let mainMenu = NSApp.mainMenu else { return }
            let menusToHide: Set<String> = [
                "File", "Файл", "", "Archivo", "Ablage",
                "Edit", "Правка", "", "Ediciуn", "Bearbeiten",
                "View", "Вид", "", "Ver", "Darstellung",
                "Help", "Справка", "", "Ayuda", "Hilfe"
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

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
    }

    @objc private func handleWindowWillClose(_ notification: Notification) {
        let closingWindow = notification.object as? NSWindow
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let showMenuBar = UserDefaults.standard.object(forKey: "showMenuBar") as? Bool ?? true
            guard showMenuBar else { return }

            let hasVisibleWindows = NSApp.windows.contains { window in
                guard window != closingWindow,
                      window.isVisible,
                      !window.isMiniaturized,
                      window.level == .normal,
                      window.canBecomeMain else { return false }
                let typeName = String(describing: type(of: window))
                return !typeName.contains("MenuBarExtra") && !typeName.contains("StatusBar")
            }

            if !hasVisibleWindows {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    @objc private func handleWindowDidBecomeKey(_ notification: Notification) {
        guard let activeWindow = notification.object as? NSWindow,
              isMainAppWindow(activeWindow) else { return }
        AppDelegate.closeMenuBarExtra()
    }

    private func isMainAppWindow(_ window: NSWindow) -> Bool {
        guard window.level == .normal, window.canBecomeMain else { return false }
        let typeName = String(describing: type(of: window))
        return !typeName.contains("MenuBarExtra") && !typeName.contains("StatusBar")
    }

    static func closeMenuBarExtra() {
        for window in NSApp.windows where window.isVisible {
            let typeName = String(describing: type(of: window))
            if typeName.contains("MenuBarExtra") || typeName.contains("StatusBar") {
                window.orderOut(nil)
            }
        }
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    
    static func confirmAndRestart(language: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .informational
            
            switch language {
            case "ru":
                alert.messageText = "Перезапустить приложение для применения языка?"
                alert.informativeText = "Чтобы обновить системные пункты меню macOS, требуется перезапуск MacInfo."
                alert.addButton(withTitle: "Перезапустить")
                alert.addButton(withTitle: "Позже")
            case "zh-Hans":
                alert.messageText = ""
                alert.informativeText = " MacInfo  macOS "
                alert.addButton(withTitle: "")
                alert.addButton(withTitle: "")
            case "es":
                alert.messageText = "їReiniciar la aplicaciуn para aplicar el idioma?"
                alert.informativeText = "Es necesario reiniciar MacInfo para actualizar los menъs del sistema de macOS."
                alert.addButton(withTitle: "Reiniciar")
                alert.addButton(withTitle: "Mбs tarde")
            case "de":
                alert.messageText = "App neu starten, um die Sprache anzuwenden?"
                alert.informativeText = "MacInfo muss neu gestartet werden, um die macOS-Systemmenьs zu aktualisieren."
                alert.addButton(withTitle: "Neu starten")
                alert.addButton(withTitle: "Spдter")
            default:
                alert.messageText = "Restart the application to apply the language?"
                alert.informativeText = "MacInfo needs to restart to update macOS system menu items."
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
