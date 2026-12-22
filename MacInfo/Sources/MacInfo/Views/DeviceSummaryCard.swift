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
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
            GridRow(alignment: .center) {
                DeviceIllustration(modelIdentifier: h.model, modelName: h.modelName)
                    .frame(width: 124, height: 62)
                    .gridColumnAlignment(.trailing)
                
                VStack(alignment: .leading, spacing: 3) {
                    Text(h.modelName.components(separatedBy: " (").first ?? h.modelName)
                        .font(.system(size: 20, weight: .bold))
                    Text(h.os)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.75))
                    Text(h.modelName == h.model ? "\(h.model) · \(h.architecture)" : "\(h.modelName) - \(h.model)")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.65))
                }
                .gridColumnAlignment(.leading)
            }
            
            Color.clear
                .frame(height: 14)
                .gridCellUnsizedAxes([.horizontal, .vertical])
            
            GridRow {
                caption(processorTitle)
                value("\(h.chip) (\(L("\(h.coreCount) ядер")))")
            }
            GridRow {
                caption(L("Память"))
                value([Fmt.bytes(h.memory), h.memoryDetails].compactMap { $0 }.joined(separator: " "))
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
            GridRow {
                caption(L("Загрузчик"))
                value(h.bootloader)
            }
        }
        .padding(.vertical, 32)
        .padding(.horizontal, 36)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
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
            .foregroundStyle(.primary.opacity(0.55))
            //.gridColumnAlignment(.trailing)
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
                .font(.system(size: 14))
                .textSelection(.enabled)
            if h.serial != nil {
                Button { revealedSerial.toggle() } label: {
                    Image(systemName: revealedSerial ? "eye" : "eye.slash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary.opacity(0.45))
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
            
            if name.contains("macbook") || id.contains("macbook") || id.contains("book") || ["mac16,12", "mac16,13", "mac17,3", "mac17,4", "mac16,1", "mac16,5", "mac16,6", "mac16,7", "mac16,8", "mac17,2", "mac17,6", "mac17,7", "mac17,8", "mac17,9"].contains(id) {
                LaptopIllustration()
            } else if name.contains("mac mini") || id.contains("mini") || id == "mac16,10" || id == "mac16,11" || id == "mac14,3" || id == "mac14,12" {
                if (id == "mac16,10" || id == "mac16,11" || name.contains("m4") || name.contains("m5")),
                   NSImage(systemSymbolName: "macmini.gen3", accessibilityDescription: nil) != nil {
                    symbolView("macmini.gen3")
                } else {
                    symbolView("macmini")
                }
            } else if name.contains("mac studio") || id.contains("studio") || ["mac13,1", "mac13,2", "mac14,13", "mac14,14", "mac15,14", "mac16,9"].contains(id) {
                symbolView("macstudio")
            } else if name.contains("mac pro") || id.contains("macpro") || id == "mac14,8" {
                if id == "macpro6,1" {
                    symbolView("macpro.gen2")
                } else if id.hasPrefix("macpro1") || id.hasPrefix("macpro2") || id.hasPrefix("macpro3") || id.hasPrefix("macpro4") || id.hasPrefix("macpro5") {
                    symbolView("macpro.gen1")
                } else {
                    symbolView("macpro.gen3")
                }
            } else if name.contains("imac") || id.contains("imac") || ["mac15,4", "mac15,5", "mac16,2", "mac16,3"].contains(id) {
                symbolView("desktopcomputer")
            } else {
                symbolView("desktopcomputer")
            }
        }
    }
    
    private func symbolView(_ symbolName: String) -> some View {
        Image(systemName: symbolName)
            .font(.system(size: 52, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
    
}

