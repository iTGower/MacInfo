//
//  BootloaderDetector.swift
//  MacInfo
//
//  Created by iTGemini on 10.12.2026.
//

import Darwin
import Foundation
import IOKit

public enum BootloaderDetector {
    private static let openCoreGUID = "4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102"
    private static let openCoreVersionKey = "\(openCoreGUID):opencore-version"
    
    public static func detect() -> String {
        let raw = resolveBootloader()
        return raw.components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
    
    private static func resolveBootloader() -> String {
        if (sysctlString("machdep.cpu.brand_string") ?? "").contains("Apple") {
            return "Apple iBoot"
        }
        
        if let nvramValue = readNVRAMString(key: openCoreVersionKey),
           let parsed = parseOpenCoreVersion(nvramValue) {
            return parsed
        }
        
        if let shellValue = nvramCLIValue(key: openCoreVersionKey),
           let parsed = parseOpenCoreVersion(shellValue) {
            return parsed
        }
        
        if let ocFromRegistry = findOpenCoreInRegistry() {
            return ocFromRegistry
        }
        
        if let ocFromDump = detectOpenCoreViaFullNvramDump() {
            return ocFromDump
        }
        
        if hasIOService("FakeSMC") {
            return "Clover"
        }
        
        if hasIOService("VirtualSMC") {
            return "OpenCore"
        }
        
        return "Apple UEFI"
    }
    
    private static func sysctlString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
    
    private static func readNVRAMString(key: String) -> String? {
        let options = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/options")
        guard options != MACH_PORT_NULL else { return nil }
        defer { IOObjectRelease(options) }
        
        guard let value = IORegistryEntryCreateCFProperty(
            options, key as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() else {
            return nil
        }
        
        return decodeNVRAMValue(value)
    }
    
    private static func decodeNVRAMValue(_ value: Any) -> String? {
        let raw: String?
        if let str = value as? String {
            raw = str
        } else if let data = value as? Data {
            raw = String(data: data, encoding: .utf8)
        } else {
            return nil
        }
        
        return raw?
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private static func parseOpenCoreVersion(_ rawValue: String) -> String? {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        
        let parts = cleaned.split(separator: "-", maxSplits: 1)
        guard parts.count >= 2 else { return nil }
        
        let buildType = String(parts[0])
        let version = String(parts[1])
            .replacingOccurrences(of: " ", with: ".")
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        
        let formattedBuildType: String
        switch buildType {
        case "REL": formattedBuildType = "(Release)"
        case "DEB": formattedBuildType = "(Debug)"
        default: formattedBuildType = buildType.isEmpty ? "" : "(\(buildType))"
        }
        
        return "OpenCore \(version) \(formattedBuildType)".trimmingCharacters(in: .whitespaces)
    }
    
    private static func findOpenCoreInRegistry() -> String? {
        let options = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/options")
        guard options != MACH_PORT_NULL else { return nil }
        defer { IOObjectRelease(options) }
        
        var propertiesRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(options, &propertiesRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propertiesRef?.takeRetainedValue() as NSDictionary?
                else { return nil }
        
        for key in props.allKeys {
            guard let keyStr = key as? String, keyStr.contains("opencore-version"),
                  let value = props[key],
                  let decoded = decodeNVRAMValue(value),
                  let parsed = parseOpenCoreVersion(decoded) else { continue }
            return parsed
        }
        
        let hasOCKey = props.allKeys.contains { ($0 as? String)?.contains(openCoreGUID) == true }
        return hasOCKey ? "OpenCore" : nil
    }
    
    private static func nvramCLIValue(key: String) -> String? {
        guard let output = runProcess("/usr/sbin/nvram", arguments: [key]) else { return nil }
        let parts = output.components(separatedBy: "\t")
        guard parts.count >= 2 else { return nil }
        return parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private static func detectOpenCoreViaFullNvramDump() -> String? {
        guard let output = runProcess("/usr/sbin/nvram", arguments: ["-p"]),
              output.contains(openCoreGUID) else { return nil }
        
        for line in output.components(separatedBy: .newlines) where line.contains("opencore-version") {
            let parts = line.components(separatedBy: "\t")
            if parts.count >= 2 {
                let versionPart = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = parseOpenCoreVersion(versionPart) {
                    return parsed
                }
            }
        }
        
        return "OpenCore"
    }
    
    private static func hasIOService(_ name: String) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
        if service != IO_OBJECT_NULL {
            IOObjectRelease(service)
            return true
        }
        
        let output = runProcess("/usr/sbin/ioreg", arguments: ["-p", "IOService", "-n", name, "-r", "-d", "1"]) ?? ""
        return output.contains("\"\(name)\"")
    }
    
    private static func runProcess(_ path: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}
