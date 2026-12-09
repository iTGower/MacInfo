import SwiftUI
import AppKit
import IOKit.graphics

struct DeviceSummaryCard: View {
    @EnvironmentObject private var monitor: MonitorStore
    @State private var revealedSerial = false
    @State private var screenRefreshID = UUID()
    private var h: HardwareInfo { monitor.hardware }
    private var processorTitle: String {
#if arch(arm64)
        return L("Чип")
#else
        var ret: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &ret, &size, nil, 0) == 0, ret == 1 {
            return L("Чип")
        }
        return L("Процессор")
#endif
    }
    
    var body: some View {
        VStack(spacing: 28) {
            HStack(spacing: 32) {
                DeviceIllustration(modelIdentifier: h.model, modelName: h.modelName)
                    .frame(width: 130, height: 80)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(h.modelName)
                        .font(.system(size: 26, weight: .bold))
                    Text(h.os)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.45))
                    Text("\(h.model) · \(h.architecture)")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.45))
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            
            Grid(horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    caption(processorTitle)
                    value("\(h.chip) (\(h.coreCount) cores)")
                }
                GridRow {
                    caption(L("Память"))
                    value(Fmt.bytes(h.memory))
                }
                GridRow {
                    caption(L("Графика"))
                    value(h.graphics)
                }
                GridRow(alignment: .firstTextBaseline) {
                    caption(displays.count > 1 ? L("Дисплеи") : L("Дисплей"))
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(displays.enumerated()), id: \.offset) { _, display in
                            value(display)
                        }
                    }
                    .gridColumnAlignment(.leading)
                }
                .id(screenRefreshID)
                GridRow {
                    caption(L("Загрузочный диск"))
                    value(h.startupDisk ?? "Macintosh HD")
                }
                GridRow {
                    caption(L("Серийный номер"))
                    serialRow
                }
            }
        }
        .padding(.vertical, 36)
        .padding(.horizontal, 40)
        .frame(maxWidth: 640)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screenRefreshID = UUID()
        }
    }
    
    private var displays: [String] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            return [L("Встроенный дисплей")]
        }
        return screens.map { screen in
            let name = screen.localizedName
            let width = Int(screen.frame.width)
            let height = Int(screen.frame.height)
            return "\(name) (\(width) x \(height))"
        }
    }
    
    private func caption(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }
    
    private func value(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .gridColumnAlignment(.leading)
    }
    
    private var serialRow: some View {
        HStack(spacing: 8) {
            Text(h.serial.map { revealedSerial ? $0 : "••••••••••••" } ?? "—")
                .font(.system(size: 13))
                .textSelection(.enabled)
            if h.serial != nil {
                Button { revealedSerial.toggle() } label: {
                    Image(systemName: revealedSerial ? "eye.slash" : "eye")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.system(size: 12))
            }
        }
        .gridColumnAlignment(.leading)
    }
}

private struct DeviceIllustration: View {
    let modelIdentifier: String
    let modelName: String
    
    var body: some View {
        if let path = UserDefaults.standard.string(forKey: "CustomLogoConstant"),
           !path.isEmpty,
           let customImage = NSImage(contentsOfFile: path) {
            Image(nsImage: {
                customImage.isTemplate = true
                return customImage
            }())
            .resizable()
            .scaledToFit()
            .foregroundStyle(.primary)
            .padding(8)
        } else {
            let id = modelIdentifier.lowercased()
            let name = modelName.lowercased()
            
            if id.contains("macbook") || id.contains("book") || name.contains("macbook") {
                LaptopIllustration()
            } else if id.contains("mini") || id.contains("mac16,") || name.contains("mac mini") {
                if id.hasPrefix("mac16,") || id.hasPrefix("mac17,") {
                    MacMiniM4Illustration()
                } else {
                    symbolView("macmini")
                }
            } else if id.contains("imac") || name.contains("imac") {
                symbolView("desktopcomputer")
            } else if id.contains("macpro") || name.contains("mac pro") {
                symbolView("macpro.gen3")
            } else if id.contains("studio") || name.contains("mac studio") {
                symbolView("macstudio")
            } else {
                symbolView("desktopcomputer")
            }
        }
    }
    
    private func symbolView(_ symbolName: String) -> some View {
        Image(systemName: symbolName)
            .resizable()
            .scaledToFit()
            .fontWeight(.medium)
            .foregroundStyle(.primary)
            .padding(8)
    }
}

private struct MacMiniM4Illustration: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.primary, lineWidth: 4.5)
                .frame(width: 84, height: 32)
            
            HStack {
                HStack(spacing: 4.5) {
                    Capsule()
                        .fill(.primary)
                        .frame(width: 2.8, height: 8.5)
                    Capsule()
                        .fill(.primary)
                        .frame(width: 2.8, height: 8.5)
                }
                
                Spacer()
                
                HStack(spacing: 5) {
                    Circle()
                        .fill(.primary)
                        .frame(width: 2.8, height: 2.8)
                    Circle()
                        .fill(.primary)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            .padding(.horizontal, 13)
            .frame(width: 84, height: 32)
        }
    }
}

