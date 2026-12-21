import Combine
import Foundation
import IOKit
import IOKit.usb
import AppKit

public struct USBControllerItem: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let driver: String
    public let pciDeviceID: String
    public let pciVendorID: String
    public let busNumber: String
}

public struct USBDeviceItem: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let manufacturer: String
    public let vendorID: String
    public let productID: String
    public let serialNumber: String
    public let speed: String
    public let locationID: String
    public let bcdDevice: String
    public let currentRequired: String
    public let currentAvailable: String
    public let extraCurrent: String
    public let busName: String
    public let mountPath: String?
    public let volumeName: String?
    public let isHub: Bool
    public let usbPortPath: String?
    public let usbConnectorType: Int?

    public var systemIconName: String {
        let lower = (name + " " + manufacturer).lowercased()
        if lower.contains("ipad") { return "ipad" }
        if lower.contains("iphone") { return "iphone" }
        if lower.contains("watch") { return "applewatch" }
        if lower.contains("airpods") { return "airpodspro" }
        if mountPath != nil || lower.contains("storage") || lower.contains("ssd") || lower.contains("flash") || lower.contains("disk") || lower.contains("card reader") || lower.contains("nvme") || lower.contains("jmicron") || lower.contains("realtek rtl92") || lower.contains("asmedia") {
            return "externaldrive.connected.to.line.below"
        }
        if lower.contains("earphone") || lower.contains("headphone") || lower.contains("headset") || lower.contains("earbud") {
            return "headphones"
        }
        if lower.contains("speaker") || lower.contains("audio system") || lower.contains("soundbar") {
            return "hifispeaker"
        }
        if lower.contains("audio") || lower.contains("dac") || lower.contains("microphone") || lower.contains("mic ") || lower.contains("sound") || lower.contains("ktmicro") {
            return "speaker.wave.2"
        }
        if lower.contains("camera") || lower.contains("webcam") || lower.contains("video") || lower.contains("0x046d:0x08") { return "web.camera" }
        if lower.contains("keyboard") { return "keyboard" }
        if lower.contains("mouse") || lower.contains("trackpad") || lower.contains("a4tech") { return "computermouse" }
        if isHub || lower.contains("hub") || lower.contains("dock") { return "point.3.connected.trianglepath.dotted" }
        return "cable.connector"
    }

    public var vendorProductDisplay: String {
        let v = vendorID.isEmpty ? "—" : vendorID
        let p = productID.isEmpty ? "—" : productID
        return "\(v) : \(p)"
    }
}

@MainActor
public final class USBViewModel: ObservableObject {
    @Published public private(set) var controllers: [USBControllerItem] = []
    @Published public private(set) var devices: [USBDeviceItem] = []
    @Published public private(set) var isRefreshing: Bool = false
    @Published public var statusMessage: String? = nil

    private var notifyPort: IONotificationPortRef?
    private var addedIter: io_iterator_t = 0
    private var removedIter: io_iterator_t = 0
    private var debounceTask: Task<Void, Never>?

    public init() {
        setupHotplugMonitoring()
        reload()
    }

    deinit {
        if addedIter != 0 { IOObjectRelease(addedIter) }
        if removedIter != 0 { IOObjectRelease(removedIter) }
        if let port = notifyPort { IONotificationPortDestroy(port) }
    }

    public func reload() {
        isRefreshing = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { Self.fetchUSBTopology() }.value
            self.controllers = result.controllers
            self.devices = result.devices
            self.isRefreshing = false
        }
    }

    public func ejectVolume(at path: String) {
        let url = URL(fileURLWithPath: path)
        Task.detached(priority: .userInitiated) {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                await MainActor.run {
                    self.statusMessage = L("Устройство безопасно извлечено")
                    self.reload()
                }
            } catch {
                await MainActor.run { self.statusMessage = error.localizedDescription }
            }
        }
    }

    private func scheduleDebouncedReload() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled else { return }
            self.reload()
        }
    }

    private func setupHotplugMonitoring() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            while case let item = IOIteratorNext(iterator), item != 0 { IOObjectRelease(item) }
            guard let refcon else { return }
            let vm = Unmanaged<USBViewModel>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in vm.scheduleDebouncedReload() }
        }
        for serviceName in ["IOUSBHostDevice", "IOUSBDevice"] {
            if let matchAdd = IOServiceMatching(serviceName) {
                var iter: io_iterator_t = 0
                IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matchAdd, callback, selfPtr, &iter)
                while case let item = IOIteratorNext(iter), item != 0 { IOObjectRelease(item) }
                if addedIter == 0 { addedIter = iter }
            }
            if let matchRem = IOServiceMatching(serviceName) {
                var iter: io_iterator_t = 0
                IOServiceAddMatchingNotification(port, kIOTerminatedNotification, matchRem, callback, selfPtr, &iter)
                while case let item = IOIteratorNext(iter), item != 0 { IOObjectRelease(item) }
                if removedIter == 0 { removedIter = iter }
            }
        }
    }

    nonisolated private static func resolveUSBPortInfo(for deviceEntry: io_registry_entry_t) -> (portPath: String, connectorType: Int?)? {
        var currentEntry = deviceEntry
        IOObjectRetain(currentEntry)
        defer { IOObjectRelease(currentEntry) }

        var portName: String? = nil
        var controllerName: String? = nil
        var connectorType: Int? = nil

        for _ in 0..<12 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(currentEntry, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 else { break }
            IOObjectRelease(currentEntry)
            currentEntry = parent

            var nameBuf = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(currentEntry, &nameBuf)
            let rawName = String(cString: nameBuf)
            let cleanName = rawName.components(separatedBy: "@").first ?? rawName

            if portName == nil && (cleanName.hasPrefix("HS") || cleanName.hasPrefix("SS") || cleanName.hasPrefix("PRT") || cleanName.hasPrefix("usb-drd") || cleanName.contains("-port-")) {
                portName = cleanName
                if let val = IORegistryEntryCreateCFProperty(currentEntry, "UsbConnector" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int {
                    connectorType = val
                } else if let data = IORegistryEntryCreateCFProperty(currentEntry, "UsbConnector" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data, let first = data.first {
                    connectorType = Int(first)
                }
            }

            if controllerName == nil && (cleanName.hasPrefix("XHC") || cleanName.hasPrefix("EHC") || cleanName.hasPrefix("AS43") || cleanName.hasPrefix("AppleT81")) {
                controllerName = cleanName
                if portName != nil { break }
            }
        }

        if let ctrl = controllerName, let port = portName, ctrl != port {
            return ("\(ctrl): \(port)", connectorType)
        } else if let port = portName {
            return (port, connectorType)
        }
        return nil
    }

    nonisolated private static func fetchUSBTopology() -> (controllers: [USBControllerItem], devices: [USBDeviceItem]) {
        var ctrls: [USBControllerItem] = []
        var seenCtrlKeys = Set<String>()

        // 1. Контроллеры USB (Apple Silicon: AppleUSBHostController / Intel & Hackintosh: AppleUSBXHCIPCI, IOUSBController)
        for ctrlClass in ["AppleUSBHostController", "IOUSBController"] {
            guard let matching = IOServiceMatching(ctrlClass) else { continue }
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iter) }

            while case let service = IOIteratorNext(iter), service != 0 {
                defer { IOObjectRelease(service) }
                var nameBuf = [CChar](repeating: 0, count: 128)
                IORegistryEntryGetName(service, &nameBuf)
                let entryName = String(cString: nameBuf)

                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let props = propsRef?.takeRetainedValue() as? [String: Any] else { continue }

                let ioClass = props["IOClass"] as? String ?? entryName
                let busNumVal = (props["USBBusNumber"] as? NSNumber)?.intValue ?? (props["locationID"] as? NSNumber).map { ($0.uint32Value >> 24) }.map { Int($0) }
                let busStr = busNumVal.map { String(format: "0x%02x", $0) } ?? ""
                let key = "\(entryName)_\(busStr)"
                if seenCtrlKeys.contains(key) { continue }
                seenCtrlKeys.insert(key)

                var pciVen = ""
                var pciDev = ""
                var parent: io_registry_entry_t = 0
                if IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 {
                    defer { IOObjectRelease(parent) }
                    if let vData = IORegistryEntryCreateCFProperty(parent, "vendor-id" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data, vData.count >= 2 {
                        let v = UInt16(vData[0]) | (UInt16(vData[1]) << 8)
                        pciVen = String(format: "0x%04x", v)
                    }
                    if let dData = IORegistryEntryCreateCFProperty(parent, "device-id" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data, dData.count >= 2 {
                        let d = UInt16(dData[0]) | (UInt16(dData[1]) << 8)
                        pciDev = String(format: "0x%04x", d)
                    }
                }

                ctrls.append(USBControllerItem(
                    id: key,
                    name: entryName,
                    driver: ioClass,
                    pciDeviceID: pciDev,
                    pciVendorID: pciVen,
                    busNumber: busStr
                ))
            }
        }

        // 2. Подключённые USB-устройства (IOUSBHostDevice + IOUSBDevice для совместимости с Apple Silicon и Intel/Hackintosh)
        var devs: [USBDeviceItem] = []
        var seenDevKeys = Set<String>()
        let speedNames: [Int: String] = [
            0: "1.5 Mb/s (Low Speed)",
            1: "12 Mb/s (Full Speed)",
            2: "480 Mb/s (High Speed)",
            3: "5 Gb/s (SuperSpeed)",
            4: "10 Gb/s (SuperSpeed+)",
            5: "20 Gb/s (SuperSpeed+ 20Gb)"
        ]

        // Внешние смонтированные USB-тома для кнопки "Извлечь"
        var removableVolumes: [(name: String, path: String)] = []
        if let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey], options: [.skipHiddenVolumes]) {
            for u in urls {
                if let vals = try? u.resourceValues(forKeys: [.volumeNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey]),
                   (vals.volumeIsEjectable == true || vals.volumeIsRemovable == true) {
                    removableVolumes.append((vals.volumeName ?? u.lastPathComponent, u.path))
                }
            }
        }

        for devClass in ["IOUSBHostDevice", "IOUSBDevice"] {
            guard let matching = IOServiceMatching(devClass) else { continue }
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iter) }

            while case let service = IOIteratorNext(iter), service != 0 {
                defer { IOObjectRelease(service) }
                var nameBuf = [CChar](repeating: 0, count: 128)
                IORegistryEntryGetName(service, &nameBuf)
                let fallbackName = String(cString: nameBuf)

                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let props = propsRef?.takeRetainedValue() as? [String: Any] else { continue }

                // Пропускаем корневые симуляторы хабов (Root Hub Simulation)
                if fallbackName.lowercased().contains("root hub") { continue }

                let prodName = (props["USB Product Name"] as? String ?? props["kUSBProductString"] as? String ?? fallbackName).trimmingCharacters(in: .whitespacesAndNewlines)
                let vendName = (props["USB Vendor Name"] as? String ?? props["kUSBVendorString"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let serial = (props["USB Serial Number"] as? String ?? props["kUSBSerialNumberString"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

                let idVendor = (props["idVendor"] as? NSNumber)?.uint16Value ?? 0
                let idProduct = (props["idProduct"] as? NSNumber)?.uint16Value ?? 0
                let locNum = (props["locationID"] as? NSNumber)?.uint32Value ?? 0
                let bcdNum = (props["bcdDevice"] as? NSNumber)?.uint16Value ?? 0
                let speedCode = (props["Device Speed"] as? NSNumber)?.intValue ?? -1

                let vendorHex = idVendor > 0 ? String(format: "0x%04x", idVendor) : ""
                let productHex = idProduct > 0 ? String(format: "0x%04x", idProduct) : ""
                let locHex = locNum > 0 ? String(format: "0x%08x", locNum) : ""
                let dedupKey = "\(locHex)_\(vendorHex)_\(productHex)_\(prodName)"
                if seenDevKeys.contains(dedupKey) { continue }
                seenDevKeys.insert(dedupKey)

                let busNum = locNum > 0 ? Int(locNum >> 24) : 0
                let busLabel = ctrls.first(where: { $0.busNumber == String(format: "0x%02x", busNum) })?.name ?? (busNum > 0 ? "USB Bus \(busNum)" : "USB Bus")

                let bcdStr: String = {
                    guard bcdNum > 0 else { return "" }
                    let major = (bcdNum >> 8) & 0xFF
                    let minor = bcdNum & 0xFF
                    return String(format: "%x.%02x", major, minor)
                }()

                let reqMA = (props["kUSBCurrentRating"] as? NSNumber)?.intValue ?? 0
                let availMA = (props["Bus Power Available"] as? NSNumber)?.intValue ?? 0
                let extraMA = (props["kUSBDeviceExtraPower"] as? NSNumber)?.intValue ?? 0

                let isHub = prodName.lowercased().contains("hub") || ((props["bDeviceClass"] as? NSNumber)?.intValue == 9)

                // Сопоставляем съёмный диск, если устройство является накопителем
                var matchedMount: String? = nil
                var matchedVol: String? = nil
                let lowerAll = (prodName + " " + vendName).lowercased()
                if !isHub && (lowerAll.contains("storage") || lowerAll.contains("ssd") || lowerAll.contains("flash") || lowerAll.contains("disk") || lowerAll.contains("reader") || lowerAll.contains("nvme") || lowerAll.contains("sandisk") || lowerAll.contains("samsung") || lowerAll.contains("kingston") || lowerAll.contains("transcend")) {
                    if let vol = removableVolumes.first {
                        matchedMount = vol.path
                        matchedVol = vol.name
                    }
                }

                devs.append(USBDeviceItem(
                    id: dedupKey,
                    name: {
                        let raw = prodName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let generic = raw.isEmpty || raw == "IOUSBHostDevice" || raw == "IOUSBDevice" || raw == "AppleUSBHostDevice"
                        if generic {
                            return (!vendorHex.isEmpty && !productHex.isEmpty) ? "USB Device (\(vendorHex):\(productHex))" : "USB Device"
                        }
                        return raw
                    }(),
                    manufacturer: vendName,
                    vendorID: vendorHex,
                    productID: productHex,
                    serialNumber: serial,
                    speed: speedNames[speedCode] ?? "",
                    locationID: locHex,
                    bcdDevice: bcdStr,
                    currentRequired: reqMA > 0 ? "\(reqMA) mA" : "",
                    currentAvailable: availMA > 0 ? "\(availMA * 2) mA" : "",
                    extraCurrent: extraMA > 0 ? "\(extraMA) mA" : "",
                    busName: busLabel,
                    mountPath: matchedMount,
                    volumeName: matchedVol,
                    isHub: isHub,
                    usbPortPath: resolveUSBPortInfo(for: service)?.portPath,
                    usbConnectorType: resolveUSBPortInfo(for: service)?.connectorType
                ))
            }
        }

        devs.sort { $0.locationID < $1.locationID }
        return (ctrls, devs)
    }
}
