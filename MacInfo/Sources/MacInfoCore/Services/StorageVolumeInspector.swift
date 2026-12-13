import AppKit
import DiskArbitration
import Foundation
import IOKit

struct StorageDetailRowItem: Identifiable, Sendable {
    let id = UUID()
    let key: String
    let value: String
}

struct EFIPartitionInfo: Equatable, Sendable {
    let bsdName: String
    let mountPoint: String?
    let openCoreVersion: String?
    let configPlistPath: String?
    var isMounted: Bool { mountPoint != nil }
}

struct MountedVolumeCardModel: Identifiable, Sendable {
    let id: String
    let name: String
    let filesystem: String
    let total: Double
    let free: Double
    let percentage: Double
    let isInternal: Bool
    let isDiskImage: Bool
    let isEjectable: Bool
    let protocolName: String
    let installedSystem: String?
}

struct FolderSizeItem: Identifiable, Sendable {
    let id: String
    let name: String
    let bytes: Double
}

struct OpticalDriveItem: Identifiable, Sendable {
    let id: String
    let name: String
    let interconnect: String
    let firmware: String?
    let cache: String?
    let readCapabilities: String?
    let writeCapabilities: String?
    let mediaInserted: String?
}

struct ThunderboltBusItem: Identifiable, Sendable {
    let id: String
    let name: String
    let speed: String?
    let firmwareVersion: String?
    let domainUUID: String?
    let connectedDevices: [ThunderboltDeviceItem]
}

struct ThunderboltDeviceItem: Identifiable, Sendable {
    let id: String
    let name: String
    let vendor: String?
    let deviceID: String?
    let speed: String?
    let firmware: String?
}

enum StorageVolumeInspector {
    nonisolated static func collectVolumes() -> [MountedVolumeCardModel] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeLocalizedFormatDescriptionKey,
            .volumeIsLocalKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ),
              let session = DASessionCreate(kCFAllocatorDefault) else {
            return []
        }
        
        let installedByGroup = installedSystemByVolumeGroup(urls: urls, session: session)
        var found: [(model: MountedVolumeCardModel, sortRank: Int)] = []
        
        for url in urls {
            let path = url.path
            let isRoot = (path == "/")
            if !isRoot {
                guard path.hasPrefix("/Volumes/"), !isSystemVolume(path) else { continue }
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  (isRoot || (values.volumeIsLocal ?? false)),
                  let name = values.volumeName, !name.isEmpty,
                  let total = values.volumeTotalCapacity, total > 0,
                  let free = values.volumeAvailableCapacity else {
                continue
            }
            
            if !isRoot {
                let lowerName = name.lowercased()
                if ["recovery", "update", "preboot", " vm"].contains(where: { lowerName.contains($0) }) {
                    continue
                }
            }
            var isInternal = isRoot
            var rawProtocol = ""
            var isDiskImage = false
            var isEjectable = false
            var groupUUID: String?
            var diskDesc: [String: Any] = [:]
            
            if let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
               let desc = DADiskCopyDescription(disk) as? [String: Any] {
                diskDesc = desc
                isInternal = desc[kDADiskDescriptionDeviceInternalKey as String] as? Bool ?? isRoot
                rawProtocol = desc[kDADiskDescriptionDeviceProtocolKey as String] as? String ?? ""
                let media = mediaInfo(of: disk)
                isDiskImage = media.isDiskImage || rawProtocol == "Disk Image" || rawProtocol == "Virtual Interface"
                isEjectable = !isRoot && (
                    !isInternal || isDiskImage ||
                    (desc[kDADiskDescriptionMediaEjectableKey as String] as? Bool ?? false) ||
                    (desc[kDADiskDescriptionMediaRemovableKey as String] as? Bool ?? false)
                )
                groupUUID = volumeGroupUUID(of: disk)
            }
            
            let proto = isDiskImage
            ? "Disk Image"
            : rawProtocol.replacingOccurrences(of: " fabric$", with: "", options: [.regularExpression, .caseInsensitive])
            
            let sysDesc: String?
            if isRoot {
                let v = ProcessInfo.processInfo.operatingSystemVersion
                let build = sysctlString("kern.osversion")
                let verStr = v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
                sysDesc = "macOS \(verStr)" + (build.isEmpty ? "" : " (\(build))")
            } else {
                sysDesc = installedSystem(atVolume: path)
                ?? groupUUID.flatMap { installedByGroup[$0] }
                ?? installedLinux(atVolume: path, description: diskDesc)
            }
            
            let used = max(0, Double(total - free))
            let pct = total > 0 ? min(100, (used / Double(total)) * 100) : 0
            let fs = fileSystemDescription(values.volumeLocalizedFormatDescription) ?? "APFS"
            
            let model = MountedVolumeCardModel(
                id: path,
                name: name,
                filesystem: fs,
                total: Double(total),
                free: Double(free),
                percentage: pct,
                isInternal: isInternal,
                isDiskImage: isDiskImage,
                isEjectable: isEjectable,
                protocolName: proto,
                installedSystem: (sysDesc?.isEmpty == false) ? sysDesc : nil
            )
            let rank = isRoot ? 0 : (isDiskImage ? 3 : (isInternal ? 1 : 2))
            found.append((model, rank))
        }
        
        return found.sorted {
            if $0.sortRank != $1.sortRank { return $0.sortRank < $1.sortRank }
            return $0.model.id.localizedStandardCompare($1.model.id) == .orderedAscending
        }.map(\.model)
    }
    
    nonisolated static func inspectHardware(mountPoint: String) -> [StorageDetailRowItem] {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint) as CFURL) else {
            return []
        }
        
        let volumeBSD = DADiskGetBSDName(disk).map { String(cString: $0) }
        let tree = readIOKitTree(of: disk)
        if tree.isDiskImage {
            return volumeBSD.map { [StorageDetailRowItem(key: "BSD Name", value: $0)] } ?? []
        }
        
        let physicalBSD = volumeBSD.flatMap(physicalWholeDisk(forVolume:))
        let wholeDisk = physicalBSD.flatMap { diskutilInfo($0) } ?? [:]
        let nvme = (tree.interconnect == "Apple Fabric" || tree.interconnect == "PCI-Express")
        ? physicalBSD.flatMap(nvmeProfilerItem(bsdName:))
        : nil
        
        var rows: [StorageDetailRowItem] = []
        if let volumeBSD {
            let val = (physicalBSD != nil && physicalBSD != volumeBSD) ? "\(volumeBSD) (\(physicalBSD!))" : volumeBSD
            rows.append(StorageDetailRowItem(key: "BSD Name", value: val))
        }
        if let model = tree.model ?? (wholeDisk["MediaName"] as? String).flatMap(nonEmpty) {
            rows.append(StorageDetailRowItem(key: "Model", value: model))
        }
        if let vendor = tree.vendor {
            rows.append(StorageDetailRowItem(key: "Vendor", value: vendor))
        }
        if let firmware = tree.firmware {
            rows.append(StorageDetailRowItem(key: "Firmware", value: firmware))
        }
        if let serial = tree.serial {
            rows.append(StorageDetailRowItem(key: "Serial Number", value: serial))
        }
        if let isSSD = wholeDisk["SolidState"] as? Bool {
            rows.append(StorageDetailRowItem(key: "Medium Type", value: isSSD ? "SSD" : "HDD"))
        }
        if let busSpeed = tree.busSpeed ?? nvme.flatMap(nvmeLinkSpeed) {
            rows.append(StorageDetailRowItem(key: "Bus Speed", value: busSpeed))
        }
        if let trim = tree.trim ?? (nvme?["spnvme_trim_support"] as? String).map({ $0 == "Yes" }) {
            rows.append(StorageDetailRowItem(key: "TRIM Support", value: trim ? "Yes" : "No"))
        }
        if let blockSize = wholeDisk["DeviceBlockSize"] as? Int, blockSize > 0 {
            rows.append(StorageDetailRowItem(key: "Block Size", value: "\(blockSize) B"))
        }
        return rows
    }
    nonisolated static func eject(mountPoint: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            if let wholeDisk = wholeDiskBSDName(forVolume: mountPoint) {
                try runCapturingError("/usr/sbin/diskutil", ["eject", wholeDisk])
            } else {
                try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: mountPoint))
            }
        }.value
    }
    
    nonisolated static func efiPartition(forMountPoint mountPoint: String) -> EFIPartitionInfo? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint) as CFURL),
              let bsdPtr = DADiskGetBSDName(disk),
              let physicalDisk = physicalWholeDisk(forVolume: String(cString: bsdPtr)),
              isBSDName(physicalDisk),
              let data = SystemCommand.data("/usr/sbin/diskutil", ["list", "-plist", physicalDisk], timeout: 15),
              !data.isEmpty,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = plist["AllDisksAndPartitions"] as? [[String: Any]] else {
            return nil
        }
        
        let partitions = entries.flatMap { ($0["Partitions"] as? [[String: Any]]) ?? [] }
        guard let efi = partitions.first(where: { ($0["Content"] as? String) == "EFI" }),
              let efiBSD = efi["DeviceIdentifier"] as? String else {
            return nil
        }
        let mounted = (diskutilInfo(efiBSD)?["MountPoint"] as? String).flatMap(nonEmpty)
        var ocVer: String?
        var cfgPath: String?
        if let mp = mounted {
            let ocDir = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC")
            let cfg = ocDir.appendingPathComponent("config.plist")
            if FileManager.default.fileExists(atPath: cfg.path) {
                cfgPath = cfg.path
            }
            let ocBin = ocDir.appendingPathComponent("OpenCore.efi")
            if let data = try? Data(contentsOf: ocBin, options: .mappedIfSafe),
               let text = String(data: data, encoding: .isoLatin1),
               let range = text.range(of: #"REL-\d{3}-\d{4}-\d{2}-\d{2}|DBG-\d{3}-\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
                let raw = String(text[range])
                let parts = raw.split(separator: "-")
                if parts.count >= 2, parts[1].count == 3 {
                    let digits = Array(parts[1])
                    ocVer = "OpenCore \(digits[0]).\(digits[1]).\(digits[2]) (\(parts[0]))"
                } else {
                    ocVer = raw
                }
            }
        }
        return EFIPartitionInfo(bsdName: efiBSD, mountPoint: mounted, openCoreVersion: ocVer, configPlistPath: cfgPath)
    }
    
    nonisolated static func mountEFI(_ efi: EFIPartitionInfo) async throws {
        try await runEFIAction("mount", bsdName: efi.bsdName)
    }
    
    nonisolated static func unmountEFI(_ efi: EFIPartitionInfo) async throws {
        try await runEFIAction("unmount", bsdName: efi.bsdName)
    }
    
    private struct EFIError: LocalizedError { let errorDescription: String? }
    
    nonisolated private static func runEFIAction(_ verb: String, bsdName: String) async throws {
        guard bsdName.range(of: #"^disk\d+s\d+$"#, options: .regularExpression) != nil else {
            throw EFIError(errorDescription: "Invalid disk identifier: \(bsdName)")
        }
        try await Task.detached(priority: .userInitiated) {
            if (try? runCapturingError("/usr/sbin/diskutil", [verb, bsdName])) != nil { return }
            let script = "do shell script \"/usr/sbin/diskutil \(verb) \(bsdName)\" with administrator privileges"
            do {
                try runCapturingError("/usr/bin/osascript", ["-e", script])
            } catch let error as EFIError where error.errorDescription?.contains("(-128)") == true {
                throw CancellationError()
            }
        }.value
    }
    private struct IOKitTree {
        var isDiskImage = false
        var interconnect: String?
        var model: String?
        var vendor: String?
        var firmware: String?
        var serial: String?
        var trim: Bool?
        var busSpeed: String?
    }
    
    nonisolated private static func readIOKitTree(of disk: DADisk) -> IOKitTree {
        var tree = IOKitTree()
        var current = DADiskCopyIOMedia(disk)
        while current != 0 {
            if IOObjectConformsTo(current, "IOHDIXHDDrive") != 0 || IOObjectConformsTo(current, "IOHDIXController") != 0 {
                tree.isDiskImage = true
                IOObjectRelease(current)
                break
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(current, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let props = propsRef?.takeRetainedValue() as? [String: Any] {
                if let device = props["Device Characteristics"] as? [String: Any] {
                    tree.model = tree.model ?? (device["Product Name"] as? String).flatMap(nonEmpty)
                    tree.vendor = tree.vendor ?? (device["Vendor Name"] as? String).flatMap(nonEmpty)
                    tree.serial = tree.serial ?? (device["Serial Number"] as? String).flatMap(nonEmpty)
                    if tree.firmware == nil, let rev = (device["Product Revision Level"] as? String).flatMap(nonEmpty), rev != "0" {
                        tree.firmware = rev
                    }
                }
                if let proto = props["Protocol Characteristics"] as? [String: Any] {
                    tree.interconnect = tree.interconnect ?? proto["Physical Interconnect"] as? String
                    tree.trim = tree.trim ?? proto["TRIM Supported"] as? Bool
                    if tree.busSpeed == nil, let speed = proto["Link Speed"] as? String {
                        tree.busSpeed = (proto["Link Width"] as? String).map { "\(speed) (\($0))" } ?? speed
                    }
                }
                if tree.busSpeed == nil, let usbSpeed = props["Device Speed"] as? Int {
                    tree.busSpeed = switch usbSpeed {
                    case 0: "USB 1.0 (1.5 Mb/s)"
                    case 1: "USB 1.1 (12 Mb/s)"
                    case 2: "USB 2.0 (480 Mb/s)"
                    case 3: "USB 3.2 Gen 1 (5 Gb/s)"
                    case 4: "USB 3.2 Gen 2 (10 Gb/s)"
                    case 5: "USB 3.2 Gen 2x2 (20 Gb/s)"
                    default: "USB"
                    }
                }
                tree.model = tree.model ?? (props["USB Product Name"] as? String).flatMap(nonEmpty)
                tree.serial = tree.serial ?? (props["USB Serial Number"] as? String).flatMap(nonEmpty)
            }
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            if status != KERN_SUCCESS { break }
            current = parent
        }
        if tree.vendor == nil, tree.model?.uppercased().hasPrefix("APPLE") == true { tree.vendor = "Apple" }
        return tree
    }
    
    nonisolated private static func diskutilInfo(_ bsdName: String) -> [String: Any]? {
        guard isBSDName(bsdName),
              let data = SystemCommand.data("/usr/sbin/diskutil", ["info", "-plist", bsdName], timeout: 15),
              !data.isEmpty else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
    
    nonisolated private static func physicalWholeDisk(forVolume bsdName: String) -> String? {
        guard let info = diskutilInfo(bsdName) else { return nil }
        if let stores = info["APFSPhysicalStores"] as? [[String: Any]], let store = stores.first?["APFSPhysicalStore"] as? String {
            return wholeDiskName(store)
        }
        return (info["ParentWholeDisk"] as? String) ?? wholeDiskName(bsdName)
    }
    
    nonisolated private static func wholeDiskBSDName(forVolume mountPoint: String) -> String? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint) as CFURL),
              let whole = DADiskCopyWholeDisk(disk),
              let name = DADiskGetBSDName(whole) else { return nil }
        return String(cString: name)
    }
    
    nonisolated private static func wholeDiskName(_ bsdName: String) -> String {
        bsdName.range(of: #"^disk\d+"#, options: .regularExpression).map { String(bsdName[$0]) } ?? bsdName
    }
    
    nonisolated private static func isBSDName(_ name: String) -> Bool {
        name.range(of: #"^disk\d+(s\d+)*$"#, options: .regularExpression) != nil
    }
    
    nonisolated private static func nvmeProfilerItem(bsdName: String) -> [String: Any]? {
        guard let data = run("/usr/sbin/system_profiler SPNVMeDataType -json 2>/dev/null").data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPNVMeDataType"] as? [[String: Any]] else { return nil }
        return controllers.flatMap { ($0["_items"] as? [[String: Any]]) ?? [] }.first { ($0["bsd_name"] as? String) == bsdName }
    }
    
    nonisolated private static func nvmeLinkSpeed(_ device: [String: Any]) -> String? {
        guard let speed = (device["spnvme_linkspeed"] as? String).flatMap(nonEmpty) else { return nil }
        return (device["spnvme_linkwidth"] as? String).flatMap(nonEmpty).map { "\(speed) (\($0))" } ?? speed
    }
    nonisolated private static func installedSystem(atVolume path: String) -> String? {
        installedMacOS(atVolume: path) ?? installedWindows(atVolume: path)
    }
    
    nonisolated private static func installedMacOS(atVolume path: String) -> String? {
        let plist = URL(fileURLWithPath: path).appendingPathComponent("System/Library/CoreServices/SystemVersion.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = info["ProductVersion"] as? String else { return nil }
        let build = (info["ProductBuildVersion"] as? String).map { " (\($0))" } ?? ""
        return "macOS \(version)\(build)"
    }
    
    nonisolated private static func installedWindows(atVolume path: String) -> String? {
        let root = URL(fileURLWithPath: path)
        guard let win = child(named: "Windows", of: root),
              let sys32 = child(named: "System32", of: win),
              let kernel = child(named: "ntoskrnl.exe", of: sys32) else { return nil }
        let ver = child(named: "kernel32.dll", of: sys32).flatMap(peFileVersion) ?? peFileVersion(kernel)
        guard let ver else { return "Windows" }
        let rel = switch (ver.major, ver.minor) {
        case (10, _): ver.build >= 22000 ? "11" : "10"
        case (6, 3): "8.1"
        case (6, 2): "8"
        case (6, 1): "7"
        default: ""
        }
        return "Windows\(rel.isEmpty ? "" : " \(rel)") (\(ver.major).\(ver.minor).\(ver.build))"
    }
    
    nonisolated private static func installedLinux(atVolume path: String, description: [String: Any]) -> String? {
        let part = (description[kDADiskDescriptionMediaContentKey as String] as? String ?? "").uppercased()
        let fs = (description[kDADiskDescriptionVolumeKindKey as String] as? String ?? "").lowercased()
        let linuxTypes: Set<String> = ["0FC63DAF-8483-4772-8E79-3D69D8477DE4", "44479540-F297-41B2-9AF7-D131D5F0458A", "4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709", "B921B045-1DF0-41C3-AF44-4C6F280D3FAE", "0X83"]
        let linuxFS = ["ext2", "ext3", "ext4", "extfs", "extendfs", "btrfs", "xfs", "f2fs"]
        let distro = linuxDistribution(atVolume: path)
        guard linuxTypes.contains(part) || linuxFS.contains(where: fs.contains) || distro != nil else { return nil }
        return distro ?? "Linux"
    }
    
    nonisolated private static func linuxDistribution(atVolume path: String) -> String? {
        let root = URL(fileURLWithPath: path)
        for rel in ["usr/lib/os-release", "etc/os-release"] {
            guard let text = try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8) else { continue }
            var fields: [String: String] = [:]
            for line in text.split(whereSeparator: \.isNewline) {
                let pair = line.split(separator: "=", maxSplits: 1)
                if pair.count == 2 {
                    fields[String(pair[0]).trimmingCharacters(in: .whitespaces)] = String(pair[1]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                }
            }
            return fields["PRETTY_NAME"] ?? fields["NAME"] ?? "Linux"
        }
        return nil
    }
    
    nonisolated private static func child(named name: String, of folder: URL) -> URL? {
        let exact = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: exact.path) { return exact }
        let items = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return items.first { $0.caseInsensitiveCompare(name) == .orderedSame }.map { folder.appendingPathComponent($0) }
    }
    
    nonisolated private static func peFileVersion(_ url: URL) -> (major: Int, minor: Int, build: Int)? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let range = data.range(of: Data([0xBD, 0x04, 0xEF, 0xFE])),
              range.lowerBound + 24 <= data.endIndex else { return nil }
        func dword(_ offset: Int) -> UInt32 {
            let start = range.lowerBound + offset
            return data[start..<start + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        }
        let ms = dword(16), ls = dword(20)
        let major = Int(ms >> 16)
        return major > 0 ? (major, Int(ms & 0xFFFF), Int(ls >> 16)) : nil
    }
    
    nonisolated private static func installedSystemByVolumeGroup(urls: [URL], session: DASession) -> [String: String] {
        var result: [String: String] = [:]
        for url in urls where url.path.hasPrefix("/Volumes/") {
            guard let sys = installedMacOS(atVolume: url.path),
                  let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
                  let group = volumeGroupUUID(of: disk) else { continue }
            result[group] = sys
        }
        return result
    }
    
    nonisolated private static func volumeGroupUUID(of disk: DADisk) -> String? {
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        guard let uuid = IORegistryEntryCreateCFProperty(media, "VolGroupUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
              uuid != "00000000-0000-0000-0000-000000000000" else { return nil }
        return uuid
    }
    
    nonisolated private static func isSystemVolume(_ path: String) -> Bool {
        var stats = statfs()
        guard statfs(path, &stats) == 0 else { return false }
        let mp = withUnsafePointer(to: &stats.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return mp.hasPrefix("/System/Volumes/")
    }
    
    nonisolated private static func mediaInfo(of disk: DADisk) -> (isSolidState: Bool, isDiskImage: Bool) {
        var entry = DADiskCopyIOMedia(disk)
        while entry != 0 {
            if IOObjectConformsTo(entry, "IOHDIXHDDrive") != 0 || IOObjectConformsTo(entry, "IOHDIXController") != 0 {
                IOObjectRelease(entry)
                return (true, true)
            }
            if let chars = IORegistryEntryCreateCFProperty(entry, "Device Characteristics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let medium = chars["Medium Type"] as? String {
                IOObjectRelease(entry)
                return (medium != "Rotational", false)
            }
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            if status != KERN_SUCCESS { break }
            entry = parent
        }
        return (true, false)
    }
    
    nonisolated private static func fileSystemDescription(_ described: String?) -> String? {
        guard let described,
              let driver = described.range(of: "(ExtendFS)", options: .backwards),
              driver.upperBound == described.endIndex,
              !described[..<driver.lowerBound].localizedCaseInsensitiveContains("ext") else { return described }
        return "extFS 4 (ExtendFS)"
    }
    
    nonisolated private static func sysctlString(_ name: String) -> String {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &buf, &size, nil, 0)
        return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    
    nonisolated private static func nonEmpty(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
    
    nonisolated private static func run(_ command: String) -> String {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-c", command]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
    
    nonisolated private static func runCapturingError(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let msg = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw EFIError(errorDescription: (msg?.isEmpty == false) ? msg : "\(path) failed (\(process.terminationStatus))")
        }
    }

    nonisolated static func topLargestFolders(atMountPoint mountPoint: String) -> [FolderSizeItem] {
        let targetPath = (mountPoint == "/") ? FileManager.default.homeDirectoryForCurrentUser.path : mountPoint
        let targetURL = URL(fileURLWithPath: targetPath)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: targetURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var results: [FolderSizeItem] = []
        let skipNames: Set<String> = ["Library", "System", "Volumes", "private", "dev", "cores", ".Spotlight-V100", ".Trashes"]

        for child in children {
            if mountPoint == "/" && skipNames.contains(child.lastPathComponent) { continue }
            guard let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  vals.isDirectory == true, vals.isSymbolicLink != true else { continue }
            let out = run("/usr/bin/du -sk \"\(child.path)\" 2>/dev/null")
            if let kbStr = out.split(whereSeparator: \.isWhitespace).first, let kb = Double(kbStr), kb > 1024 {
                results.append(FolderSizeItem(id: child.path, name: child.lastPathComponent, bytes: kb * 1024))
            }
        }
        return Array(results.sorted { $0.bytes > $1.bytes }.prefix(5))
    }


    private nonisolated(unsafe) static var cachedBusInfo: (timestamp: Date, optical: [OpticalDriveItem], tb: [ThunderboltBusItem])?

    nonisolated static func invalidateBusCache() {
        cachedBusInfo = nil
    }

    nonisolated static func collectOpticalAndThunderbolt() -> (optical: [OpticalDriveItem], tb: [ThunderboltBusItem]) {
        if let cached = cachedBusInfo, Date().timeIntervalSince(cached.timestamp) < 15 {
            return (cached.optical, cached.tb)
        }
        let optical = parseOpticalDrives()
        let tb = parseThunderboltBuses()
        cachedBusInfo = (Date(), optical, tb)
        return (optical, tb)
    }

    nonisolated static func ejectOpticalTray() async {
        await Task.detached(priority: .userInitiated) {
            _ = run("/usr/bin/drutil tray eject 2>/dev/null")
        }.value
    }

    nonisolated private static func parseOpticalDrives() -> [OpticalDriveItem] {
        guard let root = profilerJSON("SPDiscBurningDataType"),
              let items = root["SPDiscBurningDataType"] as? [[String: Any]] else { return [] }

        return items.enumerated().map { idx, d in
            let name = (d["_name"] as? String) ?? "Optical Drive"
            let bus = (d["device_interconnect"] as? String) ?? "—"
            let fw = d["device_firmware"] as? String
            let cache = d["device_cache"] as? String
            let cdWrite = (d["device_cdwrite"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let dvdWrite = (d["device_dvdwrite"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let bdWrite = (d["device_bdwrite"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let writeCaps = [cdWrite, dvdWrite, bdWrite].compactMap { $0 }.filter { !$0.isEmpty && $0 != "-" }.joined(separator: ", ")

            let cdRead = (d["device_cdread"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let dvdRead = (d["device_dvdread"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let bdRead = (d["device_bdread"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let readCaps = [cdRead, dvdRead, bdRead].compactMap { $0 }.filter { !$0.isEmpty && $0 != "-" }.joined(separator: ", ")

            var media: String?
            if let m = d["device_media"] as? [[String: Any]], let first = m.first {
                let mType = (first["media_type"] as? String) ?? (first["_name"] as? String)
                let blank = first["media_blank"] as? String
                if let mType, !mType.isEmpty {
                    media = blank == "spdisc_yes" ? "\(mType) (Blank)" : mType
                }
            }

            return OpticalDriveItem(
                id: "optical-\(idx)-\(name)",
                name: name,
                interconnect: bus,
                firmware: fw,
                cache: cache,
                readCapabilities: readCaps.isEmpty ? nil : readCaps,
                writeCapabilities: writeCaps.isEmpty ? nil : writeCaps,
                mediaInserted: media
            )
        }
    }

    nonisolated private static func parseThunderboltBuses() -> [ThunderboltBusItem] {
        guard let root = profilerJSON("SPThunderboltDataType"),
              let items = root["SPThunderboltDataType"] as? [[String: Any]] else { return [] }

        return items.enumerated().map { idx, bus in
            let rawName = (bus["_name"] as? String) ?? "Thunderbolt Bus"
            let name = rawName.replacingOccurrences(of: "thunderboltusb4_bus_", with: "Thunderbolt / USB4 · Bus ")
                .replacingOccurrences(of: "thunderbolt_bus_", with: "Thunderbolt · Bus ")
            let fw = bus["firmware_version_key"] as? String
            let uuid = bus["domain_uuid_key"] as? String
            var speed: String?
            if let receptacle = bus["receptacle_1_tag"] as? [String: Any],
               let linkSpeed = receptacle["current_speed_key"] as? String {
                speed = linkSpeed
            } else if let s = bus["current_speed_key"] as? String {
                speed = s
            }

            var connected: [ThunderboltDeviceItem] = []
            if let children = bus["_items"] as? [[String: Any]] {
                for (cIdx, child) in children.enumerated() {
                    let devName = (child["_name"] as? String) ?? "Thunderbolt Device"
                    let vendor = child["vendor_name_key"] as? String
                    let devID = child["device_id_key"] as? String
                    let devSpeed = child["current_speed_key"] as? String
                    let devFW = child["firmware_version_key"] as? String
                    connected.append(
                        ThunderboltDeviceItem(
                            id: "tb-dev-\(idx)-\(cIdx)-\(devName)",
                            name: devName,
                            vendor: vendor,
                            deviceID: devID,
                            speed: devSpeed,
                            firmware: devFW
                        )
                    )
                }
            }

            return ThunderboltBusItem(
                id: "tb-bus-\(idx)-\(name)",
                name: name,
                speed: speed,
                firmwareVersion: fw,
                domainUUID: uuid,
                connectedDevices: connected
            )
        }
    }

    nonisolated private static func profilerJSON(_ dataType: String) -> [String: Any]? {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        proc.arguments = [dataType, "-json"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

}

struct SmartDriveTelemetry: Sendable, Equatable {
    let temperatureCelsius: Int?
    let lifeRemainingPercent: Int?
}

extension StorageVolumeInspector {
    private nonisolated(unsafe) static var smartCache: [String: (ts: Date, data: SmartDriveTelemetry)] = [:]

    nonisolated static func liveSmartTelemetry(forMountPoint mountPoint: String, forceRefresh: Bool = false) -> SmartDriveTelemetry? {
        if !forceRefresh, let c = smartCache[mountPoint], Date().timeIntervalSince(c.ts) < 6.0 { return c.data }
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint) as CFURL),
              let bsdPtr = DADiskGetBSDName(disk) else { return nil }
        let bsd = wholeDiskName(String(cString: bsdPtr))
        let desc = DADiskCopyDescription(disk) as? [String: Any]
        let proto = (desc?[kDADiskDescriptionDeviceProtocolKey as String] as? String) ?? ""
        let isApple = proto.localizedCaseInsensitiveContains("Apple Fabric")

        var temp: Int?
        var life: Int?

        if let bin = StorageService.smartctlPath {
            let argSets: [[String]] = (proto == "USB")
                ? [["-j", "-A", "/dev/\(bsd)"], ["-j", "-A", "-d", "sntrealtek", "/dev/\(bsd)"], ["-j", "-A", "-d", "sntjmicron", "/dev/\(bsd)"], ["-j", "-A", "-d", "sntasmedia", "/dev/\(bsd)"], ["-j", "-A", "-d", "sat", "/dev/\(bsd)"]]
                : [["-j", "-A", "/dev/\(bsd)"]]
            for args in argSets {
                if let data = SystemCommand.data(bin, args, timeout: 6, acceptNonzero: true),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let h = StorageParser.health(json: json) {
                    if let t = h.temperature { temp = Int(t.rounded()) }
                    if let rem = h.estimatedRemaining { life = Int(rem.rounded()) }
                    if temp != nil || life != nil { break }
                }
            }
        }

        if temp == nil || life == nil {
            if let native = StorageService.nativeIOKitHealth(isAppleInternal: isApple) {
                if temp == nil, let t = native.temperature { temp = Int(t.rounded()) }
                if life == nil, let rem = native.estimatedRemaining { life = Int(rem.rounded()) }
            }
        }

        guard temp != nil || life != nil else { return nil }
        let res = SmartDriveTelemetry(temperatureCelsius: temp, lifeRemainingPercent: life)
        smartCache[mountPoint] = (Date(), res)
        return res
    }
}
