import AppKit
import Foundation
import IOKit

struct DisplayDetailItem: Identifiable {
    let id = UUID()
    let key: String
    let value: String
}

struct ConnectedDisplayItem: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let resolution: String
    let refreshRate: String
    let symbolName: String
    let isBuiltIn: Bool
    let details: [DisplayDetailItem]
}

enum DisplaysInspector {
    @MainActor
    static func collect() -> [ConnectedDisplayItem] {
        let screens = NSScreen.screens
        let profilerText = runSystemProfiler()
        
        return screens.compactMap { screen in
            guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return nil
            }
            let rawName = screen.localizedName
            let lower = rawName.lowercased()
            let isSidecar = lower.contains("sidecar") || lower.contains("ipad")
            let name = isSidecar ? "Sidecar Display" : rawName
            let isBuiltIn = CGDisplayIsBuiltin(displayID) != 0
            
            var width = Int(screen.frame.width)
            var height = Int(screen.frame.height)
            var refresh = "60 Hz"
            if let mode = CGDisplayCopyDisplayMode(displayID) {
                let scale = screen.backingScaleFactor
                width = Int(Double(mode.pixelWidth) / scale)
                height = Int(Double(mode.pixelHeight) / scale)
                if mode.refreshRate > 0 {
                    refresh = String(format: "%.0f Hz", mode.refreshRate)
                }
            }
            
            let symbol: String
            if isBuiltIn {
                symbol = lower.contains("imac") ? "desktopcomputer" : "laptopcomputer"
            } else if isSidecar {
                symbol = "ipad.landscape"
            } else if lower.contains("tv") || lower.contains("television") {
                symbol = "tv"
            } else {
                symbol = "display"
            }
            
            var details = parseProfilerSection(for: name, from: profilerText)
            details.append(contentsOf: hardwareDetails(for: displayID, screen: screen, isSidecar: isSidecar, hasProfilerData: !details.isEmpty))
            
            return ConnectedDisplayItem(
                id: displayID,
                name: name,
                resolution: "\(width) × \(height)",
                refreshRate: refresh,
                symbolName: symbol,
                isBuiltIn: isBuiltIn,
                details: details
            )
        }
    }
    
    
    private static func locKey(_ raw: String) -> String {
        switch raw {
        case "Resolution": return L("Разрешение")
        case "UI Looks like": return L("Интерфейс выглядит как")
        case "Main Display": return L("Основной дисплей")
        case "Mirror": return L("Видеоповтор")
        case "Mirror Status": return L("Статус видеоповтора")
        case "Online": return L("В сети")
        case "Rotation": return L("Поворот")
        case "Automatically Adjust Brightness": return L("Автоматическая настройка яркости")
        case "Television": return L("Телевизор")
        case "Connection Type": return L("Тип подключения")
        case "Framebuffer Depth": return L("Глубина буфера кадра")
        case "Display Serial Number": return L("Серийный номер дисплея")
        case "Display Type": return L("Тип дисплея")
        case "Adapter Type": return L("Тип адаптера")
        case "Adapter Firmware Version": return L("Версия прошивки адаптера")
        case "Ambient Brightness Enabled": return L("Датчик освещённости")
        case "True Tone": return L("True Tone")
        case "HDR": return L("HDR")
        case "Refresh Rate": return L("Частота обновления")
        case "Virtual Device": return L("Виртуальное устройство")
        default: return raw
        }
    }
    
    private static func locVal(_ raw: String) -> String {
        switch raw {
        case "Yes": return L("Да")
        case "No": return L("Нет")
        case "Off": return L("Выкл.")
        case "On": return L("Вкл.")
        case "Supported": return L("Поддерживается")
        case "Built-In": return L("Встроенный")
        case "External": return L("Внешний")
        default: return raw
        }
    }
    
    private nonisolated(unsafe) static var cachedProfilerOutput: (timestamp: Date, text: String)?

    static func invalidateCache() {
        cachedProfilerOutput = nil
    }

    private static func runSystemProfiler() -> String {
        if let cached = cachedProfilerOutput, Date().timeIntervalSince(cached.timestamp) < 15 {
            return cached.text
        }
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPDisplaysDataType"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let result = String(data: data, encoding: .utf8) ?? ""
        cachedProfilerOutput = (Date(), result)
        return result
    }
    
    private static func parseProfilerSection(for displayName: String, from rawText: String) -> [DisplayDetailItem] {
        let lines = rawText.components(separatedBy: .newlines)
        guard let displaysIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "Displays:" }) else {
            return []
        }
        var capturing = false
        var details: [DisplayDetailItem] = []
        let target = displayName.lowercased()
        
        for line in lines[(displaysIdx + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasSuffix(":") && !trimmed.contains(": ") {
                let title = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces).lowercased()
                let match = (title == target) || (target.contains("sidecar") && (title.contains("sidecar") || title.contains("ipad")))
                if match { capturing = true; continue }
                if capturing { break }
            }
            if capturing {
                let parts = trimmed.split(separator: ":", maxSplits: 1)
                if parts.count == 2 {
                    let k = String(parts[0]).trimmingCharacters(in: .whitespaces)
                    let v = String(parts[1]).trimmingCharacters(in: .whitespaces)
                    details.append(DisplayDetailItem(key: locKey(k), value: locVal(v)))
                }
            }
        }
        return details
    }
    
    @MainActor
    private static func hardwareDetails(for displayID: CGDirectDisplayID, screen: NSScreen, isSidecar: Bool, hasProfilerData: Bool) -> [DisplayDetailItem] {
        var extra: [DisplayDetailItem] = []
        if isSidecar && !hasProfilerData {
            extra.append(DisplayDetailItem(key: L("Тип подключения"), value: "AirPlay (Sidecar)"))
        }
        let sizeMM = CGDisplayScreenSize(displayID)
        if sizeMM.width > 0 && sizeMM.height > 0 {
            let diag = hypot(sizeMM.width, sizeMM.height) / 25.4
            let pxW = Double(CGDisplayPixelsWide(displayID)) * screen.backingScaleFactor
            let pxH = Double(CGDisplayPixelsHigh(displayID)) * screen.backingScaleFactor
            let ppi = hypot(pxW, pxH) / diag
            extra.append(DisplayDetailItem(
                key: L("Физический размер"),
                value: String(format: "%.0f × %.0f mm (%.1f\", %.0f PPI)", sizeMM.width, sizeMM.height, diag, ppi)
            ))
        }
        if let profile = (CGDisplayCopyColorSpace(displayID).name as String?) {
            let clean = profile.replacingOccurrences(of: "kCGColorSpace", with: "").replacingOccurrences(of: "DisplayP3", with: "Display P3")
            extra.append(DisplayDetailItem(key: L("Цветовой профиль"), value: clean))
        }
        let maxEDR = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
        if maxEDR > 1.0 {
            extra.append(DisplayDetailItem(key: L("Запас яркости HDR"), value: String(format: "%.1fx (HDR)", maxEDR)))
        }
        let vendor = CGDisplayVendorNumber(displayID)
        let model = CGDisplayModelNumber(displayID)
        if vendor != 0 || model != 0 {
            extra.append(DisplayDetailItem(key: "EDID (Vendor / Model)", value: String(format: "0x%04X / 0x%04X", vendor, model)))
        }
        if !isSidecar, let link = querySiliconFramebuffer(vendor: Int(vendor), model: Int(model), isBuiltIn: CGDisplayIsBuiltin(displayID) != 0) {
            extra.append(contentsOf: link)
        }
        return extra
    }
    
    private static func querySiliconFramebuffer(vendor: Int, model: Int, isBuiltIn: Bool) -> [DisplayDetailItem]? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            var ref: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &ref, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = ref?.takeRetainedValue() as? [String: Any] else { continue }
            let attrs = props["DisplayAttributes"] as? [String: Any]
            let prod = attrs?["ProductAttributes"] as? [String: Any]
            let trans = props["Transport"] as? [String: Any]
            let down = (trans?["Downstream"] as? String) ?? ""
            let fbV = (prod?["LegacyManufacturerID"] as? Int) ?? (props["DisplayVendorID"] as? Int)
            let fbM = (prod?["ProductID"] as? Int) ?? (props["DisplayProductID"] as? Int)
            let builtInMatch = isBuiltIn && ((props["IOMFBBuiltIn"] as? Bool == true) || ["EDP", "MIPI"].contains(down.uppercased()))
            let extMatch = !isBuiltIn && fbV == vendor && fbM == model
            guard builtInMatch || extMatch else { continue }
            
            var items: [DisplayDetailItem] = []
            if isBuiltIn {
                items.append(DisplayDetailItem(key: L("Интерфейс подключения"), value: down.isEmpty ? "eDP (Internal)" : "\(down) (Internal)"))
            } else if !down.isEmpty {
                let up = (trans?["Upstream"] as? String) ?? ""
                let label = down.uppercased() == "HDMI" ? (up.uppercased() == "DP" ? "HDMI (DP-to-HDMI)" : "HDMI") : (down.uppercased() == "DP" ? "DisplayPort / USB-C" : down)
                items.append(DisplayDetailItem(key: L("Интерфейс подключения"), value: label))
            }
            if let elems = props["ColorElements"] as? [[String: Any]], !elems.isEmpty {
                let depth = elems.compactMap { $0["Depth"] as? Int }.max() ?? 8
                let encs = Set(elems.compactMap { $0["PixelEncoding"] as? Int })
                var names: [String] = []
                if encs.contains(0) { names.append("RGB") }
                if !encs.intersection([1, 2, 3, 6]).isEmpty { names.append("YCbCr") }
                items.append(DisplayDetailItem(key: L("Глубина цвета"), value: "Up to \(depth)-bit" + (names.isEmpty ? "" : " (\(names.joined(separator: " / ")))")))
            }
            if let vrr = attrs?["SupportsVariableRefreshRate"] as? Bool {
                if vrr, let minH = attrs?["MinimumRefreshRate"] as? Int, let maxH = attrs?["MaximumRefreshRate"] as? Int, minH > 0, maxH > 0 {
                    items.append(DisplayDetailItem(key: "VRR / Adaptive Sync", value: "\(L("Да")) (\(minH)–\(maxH) Hz)"))
                } else {
                    items.append(DisplayDetailItem(key: "VRR / Adaptive Sync", value: vrr ? L("Да") : L("Нет")))
                }
            }
            if let y = prod?["YearOfManufacture"] as? Int, y > 1990 {
                let w = prod?["WeekOfManufacture"] as? Int ?? 0
                items.append(DisplayDetailItem(key: L("Дата производства"), value: w > 0 ? "\(y) (W\(w))" : "\(y)"))
            }
            return items
        }
        return nil
    }
}
