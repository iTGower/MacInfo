import Combine
//
//  HCNetworkViewModel.swift
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

import CoreWLAN
import Foundation
import IOKit
import SystemConfiguration

struct NetworkTrafficPoint: Identifiable {
    let id = UUID()
    let time: Date
    let speedBytesPerSec: Double
    let direction: String // "Download" or "Upload"
}

struct NetworkInterfaceItem: Identifiable {
    let id = UUID()
    var name: String
    let localizedName: String
    let bsdName: String
    let ipAddress: String
    let ipv6Address: String
    let subnetMask: String
    let routerAddress: String
    let dnsServers: String
    let macAddress: String
    let linkSpeed: String
    let isPrimary: Bool
    var interfaceType: String
    
    // Hardware data (Ethernet / Wi-Fi / IOKit)
    var controller: String? = nil
    var controllerIDs: String? = nil
    var driver: String? = nil
    var isBuiltIn: Bool? = nil
    
    // Wi-Fi & Continuity data
    var wifiSSID: String? = nil
    var wifiPhyMode: String? = nil
    var wifiChannel: String? = nil
    var wifiTxRate: String? = nil
    var wifiCountryCode: String? = nil
    var wifiSignalNoise: String? = nil
    var isAirDropSupported: Bool? = nil
    
    var systemIconName: String {
        let lowercasedName = name.lowercased()
        if lowercasedName.contains("thunderbolt") {
            return "bolt.fill"
        }
        switch interfaceType {
        case "IEEE80211":
            return "wifi"
        case "Ethernet":
            return "cable.connector"
        case "Bluetooth":
            return "wave.3.right"
        default:
            return "network"
        }
    }
}

@MainActor
final class NetworkHardwareViewModel: ObservableObject {
    @Published var interfaces: [NetworkInterfaceItem] = []
    @Published var downloadSpeedBytes: Double = 0.0
    @Published var uploadSpeedBytes: Double = 0.0
    @Published var trafficHistory: [NetworkTrafficPoint] = []
    
    let defaults = UserDefaults.standard
    
    private var dynamicStore: SCDynamicStore?
    private var runLoopSource: CFRunLoopSource?
    
    private var trafficTimer: Timer?
    private var lastBytesIn: UInt64 = 0
    private var lastBytesOut: UInt64 = 0
    private var lastSampleTime: Date?
    private let maxTrafficPoints = 40
    
    init() {
        reloadNetworkInterfaces()
        setupNetworkMonitoring()
    }
    
    isolated deinit {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode)
        }
        trafficTimer?.invalidate()
    }
    
    func reloadNetworkInterfaces() {
        Task {
            let collectedItems = await Task.detached(priority: .userInitiated) {
                Self.fetchAllInterfacesData()
            }.value
            self.interfaces = collectedItems
        }
    }
    // MARK: - Background Data Collection
    
    nonisolated private static func fetchAllInterfacesData() -> [NetworkInterfaceItem] {
        guard let scInterfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else {
            return []
        }
        
        let primaryInterfaceBSD = getPrimaryInterfaceBSDName()
        let globalDNS = getGlobalDNSServers()
        let hasAWDL = checkAWDLInterfaceExists()
        
        let ethernetControllers = jsonArray(run("system_profiler SPEthernetDataType -json 2>/dev/null"), key: "SPEthernetDataType")
        let airportRoot = jsonArray(run("system_profiler SPAirPortDataType -json 2>/dev/null"), key: "SPAirPortDataType")
        let airportInterfaces = airportRoot.flatMap { $0["spairport_airport_interfaces"] as? [[String: Any]] ?? [] }
        
        var items: [NetworkInterfaceItem] = []
        
        for interface in scInterfaces {
            guard let bsdName = SCNetworkInterfaceGetBSDName(interface) as? String,
                  let localizedName = SCNetworkInterfaceGetLocalizedDisplayName(interface) as? String else {
                continue
            }
            
            let (ipv4, ipv6) = getIPAddresses(for: bsdName)
            let ipAddress = ipv4 ?? ""
            let hasConnection = ipv4 != nil
            let isPrimary = (bsdName == primaryInterfaceBSD)
            
            let subnetMask = hasConnection ? (getSubnetMask(for: bsdName) ?? "—") : "—"
            let routerAddress = hasConnection ? (getRouterAddress(for: bsdName) ?? "—") : "—"
            let dnsServers = isPrimary ? globalDNS : "—"
            var rawInterfaceType = SCNetworkInterfaceGetInterfaceType(interface) as String? ?? "Unknown"
            
            let ifconfigDetails = parseIfconfig(for: bsdName)
            let scMac = SCNetworkInterfaceGetHardwareAddressString(interface) as String? ?? ""
            let macAddress: String
            if !scMac.isEmpty && scMac != "02:00:00:00:00:00" {
                macAddress = scMac
            } else if !ifconfigDetails.mac.isEmpty && ifconfigDetails.mac != "02:00:00:00:00:00" {
                macAddress = ifconfigDetails.mac
            } else {
                macAddress = "—"
            }
            let linkSpeed = ifconfigDetails.media.isEmpty ? "—" : ifconfigDetails.media
            
            var item = NetworkInterfaceItem(
                name: localizedName,
                localizedName: localizedName,
                bsdName: bsdName,
                ipAddress: ipAddress,
                ipv6Address: ipv6 ?? "—",
                subnetMask: subnetMask,
                routerAddress: routerAddress,
                dnsServers: dnsServers,
                macAddress: macAddress,
                linkSpeed: linkSpeed,
                isPrimary: isPrimary,
                interfaceType: rawInterfaceType
            )
            
            // Читаем данные из IORegistry (контроллер, драйвер, ID, built-in)
            if let registry = registryController(bsdName: bsdName) {
                item.driver = registry.driver
                item.controller = registry.model.isEmpty ? nil : registry.model
                item.controllerIDs = registry.ids.isEmpty ? nil : registry.ids
                item.isBuiltIn = registry.isBuiltIn
                if registry.driver.lowercased() == "itlwm" {
                    rawInterfaceType = "IEEE80211"
                    item.interfaceType = "IEEE80211"
                    if item.name == "Ethernet" || item.name.lowercased().hasPrefix("ethernet") {
                        item.name = "Wi-Fi"
                    }
                }
            }
            
            // Данные контроллера Ethernet из system_profiler (приоритетнее для названия модели)
            if rawInterfaceType == "Ethernet" {
                if let ctrl = ethernetControllers.first(where: { ($0["spethernet_BSD_Device_Name"] as? String) == bsdName }) {
                    if let spName = ctrl["_name"] as? String, !spName.isEmpty {
                        item.controller = spName
                    }
                    let vendor = ctrl["spethernet_vendor-id"] as? String ?? ""
                    let device = ctrl["spethernet_device-id"] as? String ?? ""
                    if !vendor.isEmpty && !device.isEmpty {
                        item.controllerIDs = "\(vendor):\(device)"
                    }
                    let rawDriver = ctrl["spethernet_driver"] as? String ?? ""
                    if !rawDriver.isEmpty {
                        item.driver = rawDriver.components(separatedBy: "-").last?.components(separatedBy: ".").last ?? rawDriver
                    }
                }
            }
            
            // Данные Wi-Fi (SPAirPortDataType + CoreWLAN)
            if rawInterfaceType == "IEEE80211" {
                if let iface = airportInterfaces.first(where: { ($0["_name"] as? String) == bsdName }) {
                    if let cardType = iface["spairport_wireless_card_type"] as? String, !cardType.isEmpty, item.controller == nil {
                        item.controller = Self.formatWirelessCardType(cardType)
                    }
                    if let country = iface["spairport_wireless_country_code"] as? String, !country.isEmpty {
                        item.wifiCountryCode = country
                    }
                    if let current = iface["spairport_current_network_information"] as? [String: Any] {
                        if let ssid = current["_name"] as? String, !ssid.lowercased().contains("redacted") {
                            item.wifiSSID = ssid
                        }
                        item.wifiPhyMode = current["spairport_network_phymode"] as? String
                        item.wifiChannel = current["spairport_network_channel"] as? String
                        if let rate = current["spairport_network_rate"] {
                            item.wifiTxRate = "\(rate) Mbps"
                        }
                        if let signalNoise = current["spairport_signal_noise"] as? String, !signalNoise.isEmpty {
                            item.wifiSignalNoise = signalNoise
                        }
                    }
                }
                
                // Fallback via CoreWLAN (if system_profiler has hidden some fields)
                if let cwIface = CWWiFiClient.shared().interface(withName: bsdName) {
                    if item.wifiCountryCode == nil, let cc = cwIface.countryCode(), !cc.isEmpty {
                        item.wifiCountryCode = cc
                    }
                    if item.wifiSignalNoise == nil && cwIface.rssiValue() != 0 {
                        item.wifiSignalNoise = "\(cwIface.rssiValue()) dBm / \(cwIface.noiseMeasurement()) dBm"
                    }
                }
                
                // Checking AirDrop/AWDL support
                let isIntelItlwm = (item.driver ?? "").lowercased().contains("itlwm")
                item.isAirDropSupported = hasAWDL && !isIntelItlwm
            }
            
            items.append(item)
        }
        
        return items.sorted { $0.isPrimary && !$1.isPrimary }
    }
    
    // MARK: - Network Monitoring
    
    private func setupNetworkMonitoring() {
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        
        let callback: SCDynamicStoreCallBack = { (_, _, info) in
            guard let info = info else { return }
            let viewModel = Unmanaged<NetworkHardwareViewModel>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in
                viewModel.reloadNetworkInterfaces()
            }
        }
        
        guard let store = SCDynamicStoreCreate(nil, "com.opusiT.MacInfo.NetworkMonitor" as CFString, callback, &context) else {
            return
        }
        self.dynamicStore = store
        
        let keys = [
            "State:/Network/Global/IPv4" as CFString,
            "State:/Network/Global/IPv6" as CFString,
            "State:/Network/Interface/.*" as CFString
        ] as CFArray
        
        SCDynamicStoreSetNotificationKeys(store, nil, keys)
        if let source = SCDynamicStoreCreateRunLoopSource(nil, store, 0) {
            self.runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
        }
    }
    // MARK: - Traffic Speed Monitoring
    
    func startTrafficMonitoring() {
        updateTrafficMetrics()
        trafficTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in }
    }
    
    private func updateTrafficMetrics() {
        let (totalIn, totalOut) = getTotalInterfaceBytes()
        let now = Date()
        
        if let lastTime = lastSampleTime {
            let elapsed = now.timeIntervalSince(lastTime)
            if elapsed > 0 {
                let deltaIn = totalIn >= lastBytesIn ? (totalIn - lastBytesIn) : 0
                let deltaOut = totalOut >= lastBytesOut ? (totalOut - lastBytesOut) : 0
                downloadSpeedBytes = Double(deltaIn) / elapsed
                uploadSpeedBytes = Double(deltaOut) / elapsed
            }
        }
        lastBytesIn = totalIn
        lastBytesOut = totalOut
        lastSampleTime = now
        trafficHistory.append(NetworkTrafficPoint(time: now, speedBytesPerSec: downloadSpeedBytes, direction: "Download"))
        trafficHistory.append(NetworkTrafficPoint(time: now, speedBytesPerSec: uploadSpeedBytes, direction: "Upload"))
        if trafficHistory.count > maxTrafficPoints * 2 {
            trafficHistory.removeFirst(2)
        }
    }
    
    private func getTotalInterfaceBytes() -> (bytesIn: UInt64, bytesOut: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }
        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            guard let nameCStr = interface.ifa_name else { continue }
            let name = String(cString: nameCStr)
            guard name.hasPrefix("en"),
                  interface.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self) else {
                continue
            }
            totalIn &+= UInt64(data.pointee.ifi_ibytes)
            totalOut &+= UInt64(data.pointee.ifi_obytes)
        }
        return (totalIn, totalOut)
    }
    
    // MARK: - Helpers & System Queries
    
    nonisolated private static func checkAWDLInterfaceExists() -> Bool {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return false }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            if let nameCStr = ptr.pointee.ifa_name, String(cString: nameCStr) == "awdl0" {
                return true
            }
        }
        return false
    }
    
    nonisolated private static func parseIfconfig(for bsdName: String) -> (mac: String, media: String) {
        let output = run("ifconfig \(bsdName) 2>/dev/null")
        var mac = ""
        var media = ""
        
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("ether ") {
                mac = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("media:") {
                let rawMedia = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                if let open = rawMedia.firstIndex(of: "("),
                   let close = rawMedia.lastIndex(of: ")"),
                   open < close {
                    media = String(rawMedia[rawMedia.index(after: open) ..< close])
                } else {
                    media = rawMedia
                }
            }
        }
        return (mac, media)
    }
    
    nonisolated private static func registryController(bsdName: String) -> (driver: String, model: String, ids: String, isBuiltIn: Bool?)? {
        guard !bsdName.isEmpty, let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let interface = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard interface != 0 else { return nil }
        defer { IOObjectRelease(interface) }
        
        // Проверяем свойство IOBuiltin у сетевого интерфейса (критично для App Store / iCloud на Hackintosh)
        var isBuiltIn: Bool? = nil
        if let builtInProp = IORegistryEntryCreateCFProperty(interface, "IOBuiltin" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool {
            isBuiltIn = builtInProp
        }
        
        var controller: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(interface, kIOServicePlane, &controller) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(controller) }
        
        var className = [CChar](repeating: 0, count: 128)
        IOObjectGetClass(controller, &className)
        let driver = String(decoding: className.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let model = IORegistryEntryCreateCFProperty(controller, "IOModel" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String ?? ""
        
        var ids = ""
        var pci: io_registry_entry_t = 0
        if IORegistryEntryGetParentEntry(controller, kIOServicePlane, &pci) == KERN_SUCCESS {
            defer { IOObjectRelease(pci) }
            if isBuiltIn == nil,
               let pciBuiltIn = IORegistryEntryCreateCFProperty(pci, "built-in" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
               let firstByte = pciBuiltIn.first {
                isBuiltIn = (firstByte == 1)
            }
            func hexID(_ key: String) -> String? {
                guard let data = IORegistryEntryCreateCFProperty(pci, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? Data, data.count >= 2 else { return nil }
                return String(format: "0x%04x", UInt16(data[0]) | UInt16(data[1]) << 8)
            }
            if let vendor = hexID("vendor-id"), let device = hexID("device-id") {
                ids = "\(vendor):\(device)"
            }
        }
        return (driver, model, ids, isBuiltIn)
    }
    
    nonisolated private static func getPrimaryInterfaceBSDName() -> String? {
        guard let set = SCDynamicStoreCreate(nil, "com.apple.NetworkConfiguration" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(set, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else {
            return nil
        }
        return dict["PrimaryInterface"] as? String
    }
    
    nonisolated private static func getSubnetMask(for interfaceName: String) -> String? {
        guard let set = SCDynamicStoreCreate(nil, "com.apple.NetworkConfiguration" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(set, "State:/Network/Interface/\(interfaceName)/IPv4" as CFString) as? [String: Any],
              let masks = dict["SubnetMasks"] as? [String] else {
            return nil
        }
        return masks.first
    }
    
    nonisolated private static func getRouterAddress(for interfaceName: String) -> String? {
        guard let set = SCDynamicStoreCreate(nil, "com.apple.NetworkConfiguration" as CFString, nil, nil) else { return nil }
        if let dict = SCDynamicStoreCopyValue(set, "State:/Network/Interface/\(interfaceName)/IPv4" as CFString) as? [String: Any],
           let router = dict["Router"] as? String {
            return router
        }
        if let globalDict = SCDynamicStoreCopyValue(set, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
           let router = globalDict["Router"] as? String {
            return router
        }
        return nil
    }
    
    nonisolated private static func getGlobalDNSServers() -> String {
        guard let set = SCDynamicStoreCreate(nil, "com.apple.NetworkConfiguration" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(set, "State:/Network/Global/DNS" as CFString) as? [String: Any],
              let servers = dict["ServerAddresses"] as? [String] else {
            return "—"
        }
        return servers.joined(separator: ", ")
    }
    
    nonisolated private static func getIPAddresses(for interfaceName: String) -> (ipv4: String?, ipv6: String?) {
        var ipv4: String?
        var ipv6: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return (nil, nil) }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            guard let nameCStr = interface.ifa_name, String(cString: nameCStr) == interfaceName,
                  let addr = interface.ifa_addr else { continue }
            let family = addr.pointee.sa_family
            if family == UInt8(AF_INET) || family == UInt8(AF_INET6) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                            &hostname, socklen_t(hostname.count), nil, socklen_t(0), NI_NUMERICHOST)
                if let nullTermIndex = hostname.firstIndex(of: 0) {
                    let ipString = String(decoding: hostname[..<nullTermIndex].map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    if family == UInt8(AF_INET), ipv4 == nil {
                        ipv4 = ipString
                    } else if family == UInt8(AF_INET6), ipv6 == nil {
                        let cleanIPv6 = ipString.components(separatedBy: "%").first ?? ipString
                        if !cleanIPv6.lowercased().hasPrefix("fe80") {
                            ipv6 = cleanIPv6
                        }
                    }
                }
            }
        }
        return (ipv4, ipv6)
    }
    nonisolated private static func run(_ command: String) -> String {
        let task = Process()
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.arguments = ["-c", command]
        task.launchPath = "/bin/zsh"
        try? task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
    nonisolated private static func jsonArray(_ output: String, key: String) -> [[String: Any]] {
        guard let data = output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { return [] }
        return json[key] as? [[String: Any]] ?? []
    }

    nonisolated private static func formatWirelessCardType(_ raw: String) -> String {
        let lower = raw.lowercased()
        let idsSuffix: String = {
            if let open = raw.firstIndex(of: "("), let close = raw[open...].firstIndex(of: ")") {
                return " " + String(raw[open...close])
            }
            return ""
        }()

        let knownChips: [(String, String)] = [
            ("0x4388", "Apple / Broadcom BCM4388 Wi-Fi 6E"),
            ("0x4387", "Apple / Broadcom BCM4387 Wi-Fi 6"),
            ("0x4378", "Apple / Broadcom BCM4378 Wi-Fi 6"),
            ("0x4377", "Apple / Broadcom BCM4377 Wi-Fi 5"),
            ("0x4364", "Apple / Broadcom BCM4364 Wi-Fi 5"),
            ("0x43ba", "Broadcom BCM43602 Wi-Fi 5"),
            ("0x43a0", "Broadcom BCM4360 Wi-Fi 5"),
            ("0x4360", "Broadcom BCM4360 Wi-Fi 5"),
            ("0x43a3", "Broadcom BCM4350 Wi-Fi 5"),
            ("0x43b1", "Broadcom BCM4352 Wi-Fi 5"),
            ("0x2723", "Intel Wi-Fi 6 AX200"),
            ("0x2725", "Intel Wi-Fi 6E AX210"),
            ("0x06f0", "Intel Wi-Fi 6 AX201"),
            ("0xa0f0", "Intel Wi-Fi 6 AX201"),
            ("0x51f0", "Intel Wi-Fi 6E AX211"),
            ("0x2526", "Intel Wireless-AC 9260"),
            ("0x9df0", "Intel Wireless-AC 9560"),
        ]
        for (devID, title) in knownChips where lower.contains(devID) {
            return title + idsSuffix
        }
        if lower.contains("0x14e4") { return "Broadcom Wi-Fi Controller" + idsSuffix }
        if lower.contains("0x8086") { return "Intel Wi-Fi Controller" + idsSuffix }
        if lower.contains("airport_extreme") { return "AirPort Extreme" + idsSuffix }
        if lower.contains("spairport_wireless_card_type") { return "AirPort Wi-Fi" + idsSuffix }
        return raw
    }

}
