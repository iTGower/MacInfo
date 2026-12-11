import SwiftUI

struct GraphicsView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @State private var displays: [ConnectedDisplayItem] = []
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(eyebrow: L("Оборудование / GPU"), title: L("Графика и дисплеи"), description: L("Графический процессор, подключённые мониторы и параметры вывода изображения."))
            MetricCard(title: monitor.hardware.graphics, icon: "cpu", tint: Palette.cyan) {
                HStack(spacing: 40) {
                    MetricRing(value: monitor.snapshot.gpu, label: L("ЗАГРУЗКА GPU"), tint: Palette.cyan, size: 150)
                    VStack(spacing: 16) {
                        DetailRow(title: L("Графический процессор"), value: monitor.hardware.graphics)
                        DetailRow(title: L("Ядра GPU"), value: monitor.hardware.gpuCores ?? "—")
                        DetailRow(title: L("Максимальная температура GPU"), value: Fmt.temperature(monitor.snapshot.temperatures.filter { $0.group == "Графика" }.map(\.value).max()))
                        DetailRow(title: L("Данные загрузки"), value: monitor.snapshot.gpu != nil ? L("Доступны · IOKit") : L("Не предоставлены системой"))
                    }
                }
                Sparkline(points: monitor.gpuHistory, tint: Palette.cyan, height: 150)
            }
            
            if !displays.isEmpty {
                HStack {
                    Text(L("Подключённые дисплеи"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Настройки дисплеев"), systemImage: "display") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
                
                ForEach(displays) { display in
                    ConnectedDisplayCard(display: display)
                }
            }
            
            MetalInformationView()
            InfoNote(text: L("Загрузка GPU читается из статистики IOAccelerator. Доступность зависит от модели Mac и версии macOS. На системах с несколькими GPU здесь показана наибольшая из доступных загрузок."))
        }
        .task { displays = await Task.detached(priority: .userInitiated) { await DisplaysInspector.collect() }.value }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            DisplaysInspector.invalidateCache()
            displays = DisplaysInspector.collect()
        }
    }
}

private struct ConnectedDisplayCard: View {
    let display: ConnectedDisplayItem
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: display.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.cyan)
                    .frame(width: 24)
                Text(display.name)
                    .font(.system(size: 14, weight: .bold))
                if display.isBuiltIn {
                    Text("Built-in")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.green.opacity(0.15)))
                }
                Spacer()
                Text("\(display.resolution) · \(display.refreshRate)")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if !display.details.isEmpty {
                Divider().opacity(0.3)
                ForEach(display.details) { item in
                    DetailRow(title: item.key, value: item.value)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}
