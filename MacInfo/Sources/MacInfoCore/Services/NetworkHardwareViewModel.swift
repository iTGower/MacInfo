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
    var configMethod: String = ""
    var serviceOrder: Int = Int.max
    var isLinkActive: Bool = false
    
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
        if lowercasedName.contains("ipad") {
            return "ipad"
        }
        if lowercasedName.contains("iphone") {
            return "iphone"
        }
        if lowercasedName.contains("thunderbolt") || interfaceType == "Bridge" {
            return "bolt.horizontal"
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
    func makePrimary(bsdName: String) {
        Task.detached(priority: .userInitiated) {
            let spServices = Self.jsonArray(Self.run("system_profiler SPNetworkDataType -json 2>/dev/null"), key: "SPNetworkDataType")
            guard let targetName = spServices.first(where: { ($0["interface"] as? String) == bsdName })?["_name"] as? String, !targetName.isEmpty else { return }
            let rawList = Self.run("networksetup -listallnetworkservices 2>/dev/null")
            var services = rawList.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") }
            guard let idx = services.firstIndex(of: targetName) else { return }
            services.remove(at: idx); services.insert(targetName, at: 0)
            let quoted = services.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }.joined(separator: " ")
            _ = Self.run("networksetup -ordernetworkservices \(quoted) 2>/dev/null")
            try? await Task.sleep(nanoseconds: 400_000_000)
            await MainActor.run { self.reloadNetworkInterfaces() }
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
        
        let spNetworkServices = jsonArray(run("system_profiler SPNetworkDataType -json 2>/dev/null"), key: "SPNetworkDataType")
        let ethernetControllers = jsonArray(run("system_profiler SPEthernetDataType -json 2>/dev/null"), key: "SPEthernetDataType")
        let airportRoot = jsonArray(run("system_profiler SPAirPortDataType -json 2>/dev/null"), key: "SPAirPortDataType")
        let airportInterfaces = airportRoot.flatMap { $0["spairport_airport_interfaces"] as? [[String: Any]] ?? [] }
        
        var items: [NetworkInterfaceItem] = []
        
        for interface in scInterfaces {
            guard let bsdName = SCNetworkInterfaceGetBSDName(interface) as? String,
                  let localizedName = SCNetworkInterfaceGetLocalizedDisplayName(interface) as? String else {
                continue
            }
            
            let (rawIPv4, ipv6) = getIPAddresses(for: bsdName)
            let validIPv4 = (rawIPv4 != nil && !rawIPv4!.hasPrefix("169.254.")) ? rawIPv4 : nil
            let ipAddress = validIPv4 ?? ""
            let hasConnection = validIPv4 != nil
            let spMatch = spNetworkServices.first(where: { ($0["interface"] as? String) == bsdName })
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
            } else if let ethDict = spMatch?["Ethernet"] as? [String: Any], let hwMac = ethDict["MAC Address"] as? String, !hwMac.isEmpty, hwMac != "02:00:00:00:00:00" {
                macAddress = hwMac
            } else {
                macAddress = "—"
            }
            let linkSpeed = ifconfigDetails.media.isEmpty ? "—" : ifconfigDetails.media
            let cfgMethod = (spMatch?["IPv4"] as? [String: Any])?["ConfigMethod"] as? String ?? ""
            let svcOrder = spMatch?["spnetwork_service_order"] as? Int ?? Int.max
            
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
                interfaceType: rawInterfaceType,
                configMethod: cfgMethod,
                serviceOrder: svcOrder,
                isLinkActive: ifconfigDetails.isActive || localizedName.lowercased().contains("iphone") || localizedName.lowercased().contains("ipad")
            )
            
            // Читаем данные из IORegistry (контроллер, драйвер, ID, built-in)
            if let registry = registryController(bsdName: bsdName) {
                item.driver = registry.driver
                if registry.driver == "AppleUSBEthernetHost" { item.isLinkActive = true }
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
                    if item.wifiSSID == nil, let ssid = cwIface.ssid(), !ssid.isEmpty { item.wifiSSID = ssid }
                    if item.wifiPhyMode == nil {
                        let phyMap: [Int: String] = [1: "802.11a", 2: "802.11b", 3: "802.11g", 4: "802.11n", 5: "802.11ac", 6: "802.11ax", 7: "802.11be"]
                        item.wifiPhyMode = phyMap[cwIface.activePHYMode().rawValue]
                    }
                    if item.wifiChannel == nil, let wlan = cwIface.wlanChannel(), wlan.channelNumber > 0 {
                        let bandMap: [Int: String] = [1: "2GHz", 2: "5GHz", 3: "6GHz"]
                        let widthMap: [Int: String] = [1: "20MHz", 2: "40MHz", 3: "80MHz", 4: "160MHz", 5: "320MHz"]
                        let extra = [bandMap[wlan.channelBand.rawValue], widthMap[wlan.channelWidth.rawValue]].compactMap { $0 }
                        item.wifiChannel = extra.isEmpty ? "\(wlan.channelNumber)" : "\(wlan.channelNumber) (\(extra.joined(separator: ", ")))"
                    }
                    if item.wifiTxRate == nil {
                        let rate = cwIface.transmitRate()
                        if rate > 0 { item.wifiTxRate = "\(Int(rate.rounded())) Mbps" }
                    }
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
        
        // Проверяем активные en* USB-устройства в ядре (например, iPad Pro en10), которых нет в SCNetworkInterfaceCopyAll
        let knownBSDs = Set(items.map(\.bsdName))
        for n in 0...24 {
            let candidateBSD = "en\(n)"
            guard !knownBSDs.contains(candidateBSD),
                  let reg = registryController(bsdName: candidateBSD) else { continue }
            let mLower = reg.model.lowercased()
            let dLower = reg.driver.lowercased()
            guard dLower.contains("appleusbethernet") || mLower.contains("ipad") || mLower.contains("iphone") else { continue }
            let ifc = parseIfconfig(for: candidateBSD)
            let (rawIP4, ip6) = getIPAddresses(for: candidateBSD)
            let validIP4 = (rawIP4 != nil && !rawIP4!.hasPrefix("169.254.")) ? rawIP4 : nil
            let devTitle = mLower.contains("ipad") ? "iPad USB" : (mLower.contains("iphone") ? "iPhone USB" : (reg.model.isEmpty ? "USB Ethernet" : reg.model))
            var usbItem = NetworkInterfaceItem(
                name: devTitle,
                localizedName: devTitle,
                bsdName: candidateBSD,
                ipAddress: validIP4 ?? "",
                ipv6Address: ip6 ?? "—",
                subnetMask: validIP4 != nil ? (getSubnetMask(for: candidateBSD) ?? "—") : "—",
                routerAddress: validIP4 != nil ? (getRouterAddress(for: candidateBSD) ?? "—") : "—",
                dnsServers: "—",
                macAddress: ifc.mac.isEmpty ? "—" : ifc.mac,
                linkSpeed: ifc.media.isEmpty ? "—" : ifc.media,
                isPrimary: false,
                interfaceType: "Ethernet",
                configMethod: "DHCP",
                serviceOrder: 900 + n,
                isLinkActive: true
            )
            usbItem.driver = reg.driver
            usbItem.controller = reg.model.isEmpty ? nil : reg.model
            usbItem.controllerIDs = reg.ids.isEmpty ? nil : reg.ids
            usbItem.isBuiltIn = reg.isBuiltIn
            items.append(usbItem)
        }

        // Проверяем подключённые по USB устройства Apple (iPad / iPhone через USB-C / NCM, например en10)
        let spUSB = jsonArray(run("system_profiler SPUSBDataType -json 2>/dev/null"), key: "SPUSBDataType")
        func collectAppleUSBDevices(_ nodes: [[String: Any]]) -> [[String: Any]] {
            var found: [[String: Any]] = []
            for node in nodes {
                let name = (node["_name"] as? String ?? "").lowercased()
                let vendor = (node["vendor_id"] as? String ?? "").lowercased()
                if vendor.contains("05ac") && (name.contains("ipad") || name.contains("iphone")) {
                    found.append(node)
                }
                if let sub = node["_items"] as? [[String: Any]] {
                    found.append(contentsOf: collectAppleUSBDevices(sub))
                }
            }
            return found
        }
        let appleUSBDevs = collectAppleUSBDevices(spUSB)
        for dev in appleUSBDevs {
            let rawName = dev["_name"] as? String ?? "iPad"
            let isIPad = rawName.lowercased().contains("ipad")
            let alreadyListed = items.contains {
                isIPad ? $0.name.lowercased().contains("ipad") : ($0.name.lowercased().contains("iphone") && $0.isLinkActive)
            }
            if alreadyListed { continue }

            // Ищем активный неиспользуемый en* порт (например, en10 для USB-C NCM iPad Pro)
            let usedBSDs = Set(items.map(\.bsdName))
            var matchedBSD = "usb"
            var matchedMac = "—"
            var matchedMedia = dev["device_speed"] as? String ?? "USB"
            for n in 8...24 {
                let cand = "en\(n)"
                if !usedBSDs.contains(cand) {
                    let ifc = parseIfconfig(for: cand)
                    if ifc.isActive || !ifc.media.isEmpty {
                        matchedBSD = cand
                        if !ifc.mac.isEmpty { matchedMac = ifc.mac }
                        if !ifc.media.isEmpty && ifc.media != "autoselect" { matchedMedia = ifc.media }
                        break
                    }
                }
            }

            let title = isIPad ? "iPad USB" : "iPhone USB"
            var devItem = NetworkInterfaceItem(
                name: title,
                localizedName: title,
                bsdName: matchedBSD,
                ipAddress: "",
                ipv6Address: "—",
                subnetMask: "—",
                routerAddress: "—",
                dnsServers: "—",
                macAddress: matchedMac,
                linkSpeed: matchedMedia,
                isPrimary: false,
                interfaceType: "Ethernet",
                configMethod: "DHCP",
                serviceOrder: 850,
                isLinkActive: true
            )
            devItem.controller = rawName
            devItem.driver = "AppleUSBDeviceNCM"
            devItem.isBuiltIn = false
            items.append(devItem)
        }

        // Добавляем службы из SPNetworkDataType (например, iPhone USB), которые отсутствуют в SCNetworkInterfaceCopyAll при отключённом кабеле
        let existingBSDs = Set(items.map(\.bsdName))
        for svc in spNetworkServices {
            let bsd = svc["interface"] as? String ?? ""
            let svcName = svc["_name"] as? String ?? ""
            guard !bsd.isEmpty, !svcName.isEmpty, !existingBSDs.contains(bsd) else { continue }
            let rawType = svc["type"] as? String ?? "Ethernet"
            let mappedType: String = {
                let lower = (svcName + " " + rawType).lowercased()
                if lower.contains("wi-fi") || lower.contains("airport") { return "IEEE80211" }
                if lower.contains("bluetooth") { return "Bluetooth" }
                if lower.contains("thunderbolt") || lower.contains("bridge") { return "Bridge" }
                return "Ethernet"
            }()
            let order = svc["spnetwork_service_order"] as? Int ?? Int.max
            let ethDict = svc["Ethernet"] as? [String: Any]
            let hwMac = (ethDict?["MAC Address"] as? String).flatMap { ($0.isEmpty || $0 == "02:00:00:00:00:00") ? nil : $0 } ?? "—"
            let inactiveItem = NetworkInterfaceItem(
                name: svcName,
                localizedName: svcName,
                bsdName: bsd,
                ipAddress: "",
                ipv6Address: "—",
                subnetMask: "—",
                routerAddress: "—",
                dnsServers: "—",
                macAddress: hwMac,
                linkSpeed: "—",
                isPrimary: false,
                interfaceType: mappedType,
                configMethod: "",
                serviceOrder: order
            )
            items.append(inactiveItem)
        }

        return items.sorted { lhs, rhs in
            if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
            let lhsActive = (!lhs.ipAddress.isEmpty || lhs.isLinkActive), rhsActive = (!rhs.ipAddress.isEmpty || rhs.isLinkActive)
            if lhsActive != rhsActive { return lhsActive }
            if lhs.serviceOrder != rhs.serviceOrder { return lhs.serviceOrder < rhs.serviceOrder }
            return lhs.bsdName.compare(rhs.bsdName, options: .numeric) == .orderedAscending
        }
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
    
    nonisolated private static func parseIfconfig(for bsdName: String) -> (mac: String, media: String, isActive: Bool) {
        let output = run("ifconfig \(bsdName) 2>/dev/null")
        var mac = ""
        var media = ""
        var isActiveStatus = false
        
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("ether ") {
                mac = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if trimmed == "status: active" { isActiveStatus = true }
            if trimmed.hasPrefix("media:") {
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
        return (mac, media, isActiveStatus)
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
