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
    @State private var menuBarRefreshTick = 0
    @AppStorage("menuMetrics") private var menuMetrics = MenuBarConfiguration.defaultEncoded
    @AppStorage("startMinimized") private var startMinimized = false
    @State private var didHandleInitialLaunch = false
    
    init() {
        if CommandLine.arguments.contains("--diagnostics") {
            Diagnostics.run()
            exit(0)
        }
        L10n.applySystemOverride(language)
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
                       .task { monitor.start()
                    AppUpdateChecker.shared.checkIfNeeded() }
                       .onAppear {
                           WidgetCenter.shared.reloadAllTimelines()
                           
                           DispatchQueue.main.async {
                               for window in NSApp.windows where window.identifier?.rawValue == "main" || window.canBecomeMain {
                                   window.isOpaque = false
                                   window.backgroundColor = .clear
                                   window.makeKeyAndOrderFront(nil)
                               }
                               NSApp.setActivationPolicy(.regular)
                               NSApp.activate(ignoringOtherApps: true)
                               DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                   NSApp.activate(ignoringOtherApps: true)
                                   (NSApp.delegate as? AppDelegate)?.stripUnusedTopMenus()
                               }
                               if false {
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
            CommandMenu(L("Редакторы")) {
                Button(L("Редактор снимков экрана…")) {
                    ScreenshotEditorController.shared.openFromFilePanel()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                Button(L("Вставить из буфера в редактор")) {
                    ScreenshotEditorController.shared.openClipboardImage()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                Divider()
                Button(L("Видеоредактор…")) {
                    VideoEditorController.shared.openFromFilePanel()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                Button(L("Рисовать на экране")) {
                    ScreenDrawOverlayController.shared.toggle()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                Divider()
                Button(L("Папка снимков в Finder")) {
                    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/MacInfo")
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
                Button(L("Папка видео в Finder")) {
                    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MacInfo")
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
            }
        }
        Settings {
            SettingsView()
                .environmentObject(monitor)
                .environment(\.locale, L10n.locale)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .onChange(of: language) {
                    L10n.applySystemOverride(language)
                    AppDelegate.confirmAndRestart()
                }
        }
        Window(L("О MacInfo"), id: "about") {
            AboutView().environment(\.locale, L10n.locale).id(language)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        MenuBarExtra(isInserted: $showMenuBar) {
            CompactMenuPopoverView().environmentObject(monitor).environment(\.locale, L10n.locale).id(language)
        } label: {
            MetricMenuLabel(encodedMetrics: menuMetrics)
                .environmentObject(monitor)
                .id("\(language)-\(menuMetrics)-\(menuBarRefreshTick)")
                .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                    AppDelegate.refreshStatusBarWindows()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                    menuBarRefreshTick &+= 1
                    AppDelegate.refreshStatusBarWindows()
                }
                .task { monitor.start() }
        }
        .menuBarExtraStyle(.window)
    }
    
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuObserver: NSKeyValueObservation?
    private let hiddenMenuTitles: Set<String> = [
        "File", "Файл", "文件", "Archivo", "Ablage",
        "Edit", "Правка", "编辑", "Edición", "Bearbeiten",
        "Format", "Формат", "格式", "Formato",
        "View", "Вид", "显示", "Visualización", "Ver", "Darstellung",
        "Window", "Окно", "窗口", "Ventana", "Fenster",
        "Help", "Справка", "帮助", "Ayuda", "Hilfe"
    ]

    private func installMenuFilter() {
        stripUnusedTopMenus()
        DispatchQueue.main.async { self.stripUnusedTopMenus() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.stripUnusedTopMenus() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                (NSApp.delegate as? AppDelegate)?.stripUnusedTopMenus()
            }
        }
        menuObserver = NSApp.mainMenu?.observe(\.items, options: [.new]) { _, _ in
            DispatchQueue.main.async {
                (NSApp.delegate as? AppDelegate)?.stripUnusedTopMenus()
            }
        }
    }

    func stripUnusedTopMenus() {
        guard let items = NSApp.mainMenu?.items else { return }
        for item in items where hiddenMenuTitles.contains(item.title) {
            if !item.isHidden { item.isHidden = true }
        }
    }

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

        installMenuFilter()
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
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        AppDelegate.closeMenuBarExtra()
        stripUnusedTopMenus()
    }

    private func isMainAppWindow(_ window: NSWindow) -> Bool {
        guard window.level == .normal, window.canBecomeMain else { return false }
        let typeName = String(describing: type(of: window))
        return !typeName.contains("MenuBarExtra") && !typeName.contains("StatusBar")
    }

    static func refreshStatusBarWindows() {
        let redraw = {
            for window in NSApp.windows where window.level == .statusBar {
                window.contentView?.needsDisplay = true
                window.contentView?.subviews.forEach { $0.needsDisplay = true }
                window.displayIfNeeded()
            }
        }
        redraw()
        DispatchQueue.main.async { redraw() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { redraw() }
    }

    static func closeMenuBarExtra() {
        for window in NSApp.windows where window.isVisible {
            let typeName = String(describing: type(of: window))
            guard typeName.contains("MenuBarExtra"),
                  !typeName.contains("StatusBar"),
                  window.level != .statusBar else { continue }
            window.orderOut(nil)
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

    func applicationWillTerminate(_ notification: Notification) {
        LocalAIService.shared.stopEngine()
    }

    static func confirmAndRestart() {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L("Перезапустить приложение для применения языка?")
            alert.informativeText = L("Чтобы обновить системные пункты меню macOS, требуется перезапуск MacInfo.")
            alert.addButton(withTitle: L("Перезапустить"))
            alert.addButton(withTitle: L("Позже"))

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
