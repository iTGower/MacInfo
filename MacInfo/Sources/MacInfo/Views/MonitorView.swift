import SwiftUI
import Combine
import QuartzCore

@MainActor
final class DisplayFPSMonitor: ObservableObject {
    @Published private(set) var fps: Int = 0
    private var displayLink: CADisplayLink?
    private var frameCount = 0
    private var lastTimestamp: CFTimeInterval = 0
    
    func setActive(_ active: Bool) {
        if active {
            start()
        } else {
            stop()
        }
    }
    
    private func start() {
        guard displayLink == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        lastTimestamp = 0
        frameCount = 0
        
        let link = screen.displayLink(target: self, selector: #selector(handleFrame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }
    
    @objc private func handleFrame(_ link: CADisplayLink) {
        let timestamp = link.timestamp
        if lastTimestamp == 0 {
            lastTimestamp = timestamp
            return
        }
        frameCount += 1
        let elapsed = timestamp - lastTimestamp
        if elapsed >= 1.0 {
            fps = Int((Double(frameCount) / elapsed).rounded())
            frameCount = 0
            lastTimestamp = timestamp
        }
    }
    
    private func stop() {
        displayLink?.invalidate()
        displayLink = nil
        fps = 0
    }
}

struct MonitorView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @AppStorage("monitorPanels") private var encoded = MonitorConfiguration.defaultEncoded
    @AppStorage("monitorCombined") private var combined = false
    @AppStorage("menuMetrics") private var menuMetrics = MenuBarConfiguration.defaultEncoded
    @AppStorage("showMenuBar") private var showMenuBar = true
    private var configuration: MonitorConfiguration { MonitorConfiguration(encoded: encoded) }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(eyebrow: L("Всё под контролем"), title: L("Мониторинг"), description: L("Настройте живые панели и показатель в строке меню."))
            HStack {
                Toggle(L("Единая колонка"), isOn: $combined).toggleStyle(.switch)
                Spacer()
                Button(monitor.paused ? L("Продолжить мониторинг") : L("Приостановить мониторинг"), systemImage: monitor.paused ? "play.fill" : "pause.fill") { monitor.paused.toggle() }
            }
            DisclosureGroup(L("Настроить панели")) {
                MetricCard(title: L("Настроить панели"), icon: "slider.horizontal.3") {
                    Toggle(L("Показывать строку меню"), isOn: $showMenuBar)
                    MenuMetricPicker(encoded: $menuMetrics)
                    Divider()
                    ForEach(configuration.panels + MonitorPanel.allCases.filter { !configuration.panels.contains($0) }) { panel in
                        HStack {
                            Toggle(panel.title, isOn: Binding(get: { configuration.panels.contains(panel) }, set: { enabled in
                                var updated = configuration; updated.set(panel, enabled: enabled); encoded = updated.encoded
                            }))
                            Spacer()
                            Button { move(panel, -1) } label: { Image(systemName: "arrow.up") }.disabled(configuration.panels.first == panel || !configuration.panels.contains(panel)).help(L("Переместить выше"))
                            Button { move(panel, 1) } label: { Image(systemName: "arrow.down") }.disabled(configuration.panels.last == panel || !configuration.panels.contains(panel)).help(L("Переместить ниже"))
                        }.controlSize(.small)
                    }
                    Button(L("Восстановить панели")) { encoded = MonitorConfiguration.defaultEncoded }
                }.padding(.top, 12)
            }
            LazyVGrid(columns: combined ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 320), alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(configuration.ordered(prioritizing: menuMetrics)) { panel in MonitorPanelView(panel: panel) }
            }
            if configuration.panels.isEmpty { InfoNote(text: L("Выберите панели в настройках выше.")) }
        }
    }
    private func move(_ panel: MonitorPanel, _ offset: Int) { var updated = configuration; updated.move(panel, offset: offset); encoded = updated.encoded }
}

struct MenuMetricPicker: View {
    @Binding var encoded: String
    private var config: MenuBarConfiguration { MenuBarConfiguration(encoded: encoded) }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Показатели в строке меню"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(0.45))
            ForEach(config.metrics + MenuBarMetric.allCases.filter { !config.metrics.contains($0) }) { metric in
                HStack {
                    Toggle(metric.title, isOn: Binding(
                        get: { config.metrics.contains(metric) },
                        set: { enabled in
                            var updated = config
                            updated.set(metric, enabled: enabled)
                            encoded = updated.encoded
                        }
                    ))
                    Spacer()
                    Button { move(metric, -1) } label: { Image(systemName: "arrow.up") }
                        .disabled(config.metrics.first == metric || !config.metrics.contains(metric))
                        .buttonStyle(.borderless)
                    Button { move(metric, 1) } label: { Image(systemName: "arrow.down") }
                        .disabled(config.metrics.last == metric || !config.metrics.contains(metric))
                        .buttonStyle(.borderless)
                }
                .controlSize(.small)
            }
        }
    }
    
    private func move(_ metric: MenuBarMetric, _ offset: Int) {
        var updated = config
        updated.move(metric, offset: offset)
        encoded = updated.encoded
    }
}

struct MetricMenuLabel: View {
    @EnvironmentObject private var monitor: MonitorStore
    @StateObject private var fpsMonitor = DisplayFPSMonitor()
    let encodedMetrics: String
    
    private var activeMetrics: [MenuBarMetric] {
        MenuBarConfiguration(encoded: encodedMetrics).metrics
    }
    
    private var formattedTemperature: String {
        guard let temp = monitor.snapshot.cpuTemperature else { return "—" }
        return "\(Int(temp.rounded()))°"
    }
    
    private var formattedFanSpeed: String {
        guard let fan = monitor.snapshot.fans.first(where: { $0.current > 0 || ($0.maximum ?? 0) > 0 }) else { return "—" }
        return "\(Int(fan.current.rounded()))"
    }
    
    private func stackedItem(for metric: MenuBarMetric) -> (top: String, bottom: String) {
        let s = monitor.snapshot
        switch metric {
        case .memory:
            return ("MEM", Fmt.percent(s.memory.total > 0 ? s.memory.percentage : nil))
        case .gpu:
            return ("GPU", Fmt.percent(s.gpu))
        case .storage:
            return ("SSD", Fmt.percent(s.disks.first?.percentage))
        case .battery:
            return ("BAT", Fmt.percent(s.battery.present ? s.battery.percentage : nil))
        case .temperature:
            return ("CPU", formattedTemperature)
        case .fans:
            return ("FAN", formattedFanSpeed)
        case .fps:
            return ("FPS", fpsMonitor.fps > 0 ? "\(fpsMonitor.fps)" : "—")
        default:
            return ("CPU", Fmt.percent(s.cpu.usage))
        }
    }
    
    private func formatMBps(_ bytesPerSecond: Double?) -> String {
        let mbps = max(0, (bytesPerSecond ?? 0) / 1_000_000.0)
        let formatted = mbps.formatted(.number.precision(.fractionLength(1)).locale(L10n.locale))
        return "\(formatted) \(L("МБ/с"))"
    }
    
    private var totalWidth: CGFloat {
        let iconWidth: CGFloat = 18
        guard !activeMetrics.isEmpty else { return iconWidth }
        let itemsWidth = activeMetrics.reduce(CGFloat(0)) { $0 + $1.width + ($1 == .network ? 4 : 0) }
        let spacingWidth = CGFloat(activeMetrics.count) * 6
        return iconWidth + itemsWidth + spacingWidth
    }
    
    @MainActor
    private var renderedMenuImage: NSImage {
        let content = HStack(spacing: 6) {
            Image(systemName: monitor.paused ? "pause.circle" : "waveform.path.ecg")
                .font(.system(size: 13, weight: .medium))
            
            ForEach(activeMetrics) { metric in
                if metric == .network {
                    HStack(spacing: 2) {
                        VStack(spacing: 1) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 8, weight: .bold))
                                .frame(width: 9, height: 9)
                            Image(systemName: "arrow.down")
                                .font(.system(size: 8, weight: .bold))
                                .frame(width: 9, height: 9)
                        }
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(formatMBps(monitor.snapshot.network.upload))
                            Text(formatMBps(monitor.snapshot.network.download))
                        }
                        .font(.system(size: 9, weight: .medium))
                        .monospacedDigit()
                        .frame(width: 47, alignment: .trailing)
                    }
                    .frame(width: metric.width)
                    .padding(.trailing, 4)
                } else {
                    let item = stackedItem(for: metric)
                    VStack(alignment: .leading, spacing: -1) {
                        Text(item.top)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(item.bottom)
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                    }
                    .lineLimit(1)
                    .frame(width: metric.width, alignment: .leading)
                }
            }
        }
            .foregroundStyle(.primary)
            .frame(width: totalWidth, height: 22)
        
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let nsImage = renderer.nsImage ?? NSImage()
        nsImage.isTemplate = true
        return nsImage
    }
    
    var body: some View {
        Image(nsImage: renderedMenuImage)
            .onAppear {
                fpsMonitor.setActive(activeMetrics.contains(.fps))
            }
            .onChange(of: encodedMetrics) { _, _ in
                fpsMonitor.setActive(activeMetrics.contains(.fps))
            }
    }
}

struct MonitorPanelView: View {
    @EnvironmentObject private var monitor: MonitorStore
    let panel: MonitorPanel
    private var s: SystemSnapshot { monitor.snapshot }
    
    var body: some View {
        MetricCard(title: panel.title, icon: icon, tint: tint) {
            switch panel {
            case .cpu:
                DetailRow(title: "CPU", value: Fmt.percent(s.cpu.usage))
                Sparkline(points: monitor.cpuHistory, height: 65)
                DetailRow(title: L("Пользователь"), value: Fmt.percent(s.cpu.user))
                DetailRow(title: L("Система"), value: Fmt.percent(s.cpu.system))
            case .memory:
                DetailRow(title: "RAM", value: "\(Fmt.bytes(s.memory.used)) / \(Fmt.bytes(s.memory.total))")
                Meter(value: s.memory.percentage, tint: Palette.purple)
                DetailRow(title: L("Давление памяти"), value: s.memory.pressureLabel)
                DetailRow(title: "Swap", value: Fmt.bytes(s.memory.swapUsed))
            case .gpu:
                DetailRow(title: "GPU", value: Fmt.percent(s.gpu))
                Sparkline(points: monitor.gpuHistory, tint: Palette.cyan, height: 65)
                Text(monitor.hardware.graphics).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.45))
            case .storage:
                if let disk = s.disks.first {
                    DetailRow(title: disk.name, value: Fmt.percent(disk.percentage))
                    Meter(value: disk.percentage, tint: Palette.orange)
                    Text(L("\(Fmt.bytes(disk.free)) свободно")).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.45))
                } else {
                    Text(L("Чтение накопителей…")).foregroundStyle(.primary.opacity(0.45))
                }
            case .network:
                DetailRow(title: L("Загрузка"), value: Fmt.rate(s.network.download))
                Sparkline(points: monitor.downloadHistory, tint: Palette.cyan, ceiling: nil, height: 55)
                DetailRow(title: L("Отправка"), value: Fmt.rate(s.network.upload))
            case .sensors:
                DetailRow(title: L("Температура CPU"), value: Fmt.temperature(s.cpuTemperature))
                DetailRow(title: L("Максимальная температура GPU"), value: Fmt.temperature(s.temperatures.filter { $0.group == "Графика" }.map(\.value).max()))
                ForEach(s.fans.filter { $0.current > 0 || ($0.maximum ?? 0) > 0 }) { fan in
                    DetailRow(title: fan.name, value: "\(Int(fan.current)) RPM")
                }
            case .power:
                if s.battery.present {
                    DetailRow(title: L("Батарея"), value: Fmt.percent(s.battery.percentage))
                    Meter(value: s.battery.percentage, tint: Palette.green)
                    DetailRow(title: L("Состояние аккумулятора"), value: Fmt.percent(s.battery.health))
                    DetailRow(title: L("Циклы зарядки"), value: "\(s.battery.cycles)")
                    Text(s.battery.status).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.45))
                } else {
                    Text(L("Питание от сети")).foregroundStyle(.primary.opacity(0.45))
                }
            }
        }
    }
    
    private var tint: Color {
        panel == .memory ? Palette.purple : panel == .power ? Palette.green : panel == .storage ? Palette.orange : Palette.blue
    }
    
    private var icon: String {
        switch panel {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .gpu: "display"
        case .storage: "internaldrive"
        case .network: "network"
        case .sensors: "thermometer.medium"
        case .power: "bolt"
        }
    }
}

