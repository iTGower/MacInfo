import Foundation
import IOKit

public actor StorageService {
    public init() {}
    public func inventory() -> [StorageDevice] {
        guard let list = plist(["list", "-plist", "physical"]) else { return [] }
        let apfs = plist(["apfs", "list", "-plist"]) ?? [:]
        var info: [String: [String: Any]] = [:]
        for disk in list["AllDisksAndPartitions"] as? [[String: Any]] ?? [] {
            guard let id = disk["DeviceIdentifier"] as? String, StorageParser.validDiskID(id) else { continue }
            info[id] = plist(["info", "-plist", id])
        }
        return StorageParser.devices(list: list, apfs: apfs, information: info)
    }

    public func health(disk: String) -> NVMeHealth? {
        guard StorageParser.validDiskID(disk) else { return nil }
        let diskInfo = plist(["info", "-plist", disk]) ?? [:]
        let proto = (diskInfo["BusProtocol"] as? String) ?? ""
        let isInternal = (diskInfo["Internal"] as? Bool) ?? false

        if let executable = Self.smartctlPath {
            let argSets: [[String]] = (proto == "USB")
                ? [["-j", "-a", "/dev/" + disk], ["-j", "-a", "-d", "sntrealtek", "/dev/" + disk], ["-j", "-a", "-d", "sntjmicron", "/dev/" + disk], ["-j", "-a", "-d", "sntasmedia", "/dev/" + disk], ["-j", "-a", "-d", "sat", "/dev/" + disk]]
                : [["-j", "-a", "/dev/" + disk]]
            for args in argSets {
                if let data = SystemCommand.data(executable, args, timeout: 10, acceptNonzero: true),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let parsed = StorageParser.health(json: json) {
                    return parsed
                }
            }
        }

        return Self.nativeIOKitHealth(isAppleInternal: isInternal && proto.localizedCaseInsensitiveContains("Apple"))
    }

    public nonisolated static var smartctlPath: String? {
        ["/opt/homebrew/bin/smartctl", "/usr/local/bin/smartctl"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func plist(_ arguments: [String]) -> [String: Any]? {
        guard let data = SystemCommand.data("/usr/sbin/diskutil", arguments, timeout: 15) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    nonisolated static func nativeIOKitHealth(isAppleInternal: Bool) -> NVMeHealth? {
        var temp: Double?
        var pctUsed: Double?
        var attrs: [SMARTAttribute] = []

        var iter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IONVMeController"), &iter) == KERN_SUCCESS {
            defer { IOObjectRelease(iter) }
            var svc = IOIteratorNext(iter)
            while svc != 0 {
                defer { IOObjectRelease(svc); svc = IOIteratorNext(iter) }
                var propsRef: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(svc, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                   let props = propsRef?.takeRetainedValue() as? [String: Any],
                   let smart = props["SMART Data"] as? [String: Any] {
                    if let t = smart["Temperature"] as? Int, t > 0 {
                        let c = Double(t > 200 ? t - 273 : t)
                        temp = c
                        attrs.append(SMARTAttribute(id: "temperature", title: "Температура", value: c, unit: "°C"))
                    }
                    if let u = smart["Percentage Used"] as? Int {
                        pctUsed = Double(u)
                        attrs.append(SMARTAttribute(id: "percentage_used", title: "Израсходованный ресурс", value: Double(u), unit: "%"))
                    }
                    if let sp = smart["Available Spare"] as? Int {
                        attrs.append(SMARTAttribute(id: "available_spare", title: "Доступный резерв", value: Double(sp), unit: "%"))
                    }
                    if let h = smart["Power On Hours"] as? Int {
                        attrs.append(SMARTAttribute(id: "power_on_hours", title: "Часы работы", value: Double(h), unit: "h"))
                    }
                    if let c = smart["Power Cycles"] as? Int {
                        attrs.append(SMARTAttribute(id: "power_cycles", title: "Включения", value: Double(c), unit: ""))
                    }
                }
            }
        }

        if isAppleInternal && temp == nil, let nand = readAppleSiliconNANDTemperature() {
            temp = Double(nand)
            }

        guard temp != nil || pctUsed != nil || !attrs.isEmpty else { return nil }
        return NVMeHealth(percentageUsed: pctUsed, temperature: temp, passed: true, attributes: attrs)
    }

    nonisolated static func readAppleSiliconNANDTemperature() -> Int? {
        typealias CreateFn = @convention(c) (CFAllocator?) -> CFTypeRef?
        typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Void
        typealias CopyServicesFn = @convention(c) (CFTypeRef) -> CFArray?
        typealias CopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> CFTypeRef?
        typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> CFTypeRef?
        typealias GetFloatFn = @convention(c) (CFTypeRef, Int32) -> Double

        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let symCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let symMatch = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let symCopySvc = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let symCopyProp = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let symCopyEvt = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let symFloat = dlsym(handle, "IOHIDEventGetFloatValue") else { return nil }

        let createClient = unsafeBitCast(symCreate, to: CreateFn.self)
        let setMatching = unsafeBitCast(symMatch, to: SetMatchingFn.self)
        let copyServices = unsafeBitCast(symCopySvc, to: CopyServicesFn.self)
        let copyProperty = unsafeBitCast(symCopyProp, to: CopyPropertyFn.self)
        let copyEvent = unsafeBitCast(symCopyEvt, to: CopyEventFn.self)
        let getFloat = unsafeBitCast(symFloat, to: GetFloatFn.self)

        guard let client = createClient(kCFAllocatorDefault) else { return nil }
        let matching: [String: Any] = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5]
        setMatching(client, matching as CFDictionary)
        guard let services = copyServices(client) as? [AnyObject] else { return nil }

        var nandTemps: [Double] = []
        for svc in services {
            let ref = svc as CFTypeRef
            guard let name = copyProperty(ref, "Product" as CFString) as? String else { continue }
            let low = name.lowercased()
            if low.contains("nand") || low.contains("ssd") || low.contains("nvme") {
                if let evt = copyEvent(ref, 15, 0, 0) {
                    let val = getFloat(evt, 15 << 16)
                    if val > 10.0 && val < 120.0 { nandTemps.append(val) }
                }
            }
        }
        guard !nandTemps.isEmpty else { return nil }
        return Int((nandTemps.reduce(0, +) / Double(nandTemps.count)).rounded())
    }
}
