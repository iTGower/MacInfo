import Foundation
import Metal

public actor TelemetryReader {
    private var previousTicks: [[UInt64]] = []
    private var previousNetwork: (received: Double, sent: Double, time: Double)?
    private var processes: [ProcessReading] = []
    private var disks: [DiskReading] = []
    private var previousDiskIO: [String: (read: Double, written: Double, time: Double)] = [:]
    private var tick = 0
    public init() {}
    
    public func hardware() -> HardwareInfo {
        var h = HardwareInfo()
        var reportedOS: String?
        h.startupDisk = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName
        h.displayDiagonal = HardwareDetails.builtInDisplayDiagonal()
        h.computerName = Host.current().localizedName
        h.batteryDetails = HardwareDetails.battery()
        h.gpuDevices = HardwareDetails.graphics()
        h.model = sysString("hw.model") ?? "Mac"
        h.modelName = h.model
        let rawBrand = sysString("machdep.cpu.brand_string") ?? "Apple Silicon"
        h.chip = rawBrand.replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "").replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
        h.graphics = h.chip
        h.coreCount = max(1, Int(ms_sysctl_uint("hw.logicalcpu")))
        h.performanceCores = Int(ms_sysctl_uint("hw.perflevel0.physicalcpu"))
        h.efficiencyCores = Int(ms_sysctl_uint("hw.perflevel1.physicalcpu"))
#if arch(arm64)
        h.architecture = "Apple Silicon · arm64"
#else
        h.architecture = "Intel · x86_64"
#endif
        if let data = SystemCommand.data("/usr/sbin/system_profiler", ["SPHardwareDataType", "SPDisplaysDataType", "SPNVMeDataType", "SPSoftwareDataType", "-json"], timeout: 20),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            reportedOS = (root["SPSoftwareDataType"] as? [[String: Any]])?.first?["os_version"] as? String
            if let item = (root["SPHardwareDataType"] as? [[String: Any]])?.first {
                let baseName = item["machine_name"] as? String ?? h.model
                h.serial = item["serial_number"] as? String
                h.modelName = Self.resolveMarketingModelName(modelID: h.model, serial: h.serial, fallback: baseName)
                h.chip = item["chip_type"] as? String ?? h.chip
            }
            if let gpu = (root["SPDisplaysDataType"] as? [[String: Any]])?.first {
                h.graphics = gpu["sppci_model"] as? String ?? h.chip
                h.gpuCores = gpu["sppci_cores"] as? String
            }
            if let controllers = root["SPNVMeDataType"] as? [[String: Any]],
               let drive = controllers.compactMap({ $0["_items"] as? [[String: Any]] }).flatMap({ $0 }).first {
                h.diskModel = drive["device_model"] as? String ?? drive["_name"] as? String
                h.smart = drive["smart_status"] as? String
                if let value = drive["spnvme_trim_support"] as? String { h.trim = value.lowercased().contains("yes") }
            }
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        h.os = "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(sysString("kern.osversion") ?? "—"))"
        h.os = reportedOS ?? h.os
        h.bootloader = BootloaderDetector.detect()
        h.memoryDetails = MemoryDetector.detectSuffix()
        if let detailedGraphics = GPUDetector.detect() {
            h.graphics = detailedGraphics
        }
        return h
    }
    
    public func sample() -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.uptime = ProcessInfo.processInfo.systemUptime
        snapshot.thermalState = ProcessInfo.processInfo.thermalState.rawValue
        var raw = [MSCPUTicks](repeating: MSCPUTicks(), count: 256)
        let coreCount = Int(ms_cpu_ticks(&raw, Int32(raw.count)))
        let current = raw.prefix(coreCount).map { [$0.user, $0.system, $0.idle, $0.nice] }
        if current.count == previousTicks.count, !current.isEmpty {
            let readings = zip(previousTicks, current).compactMap { MetricMath.cpuDelta(previous: $0, current: $1) }
            if !readings.isEmpty {
                snapshot.cpu.usage = readings.map(\.usage).reduce(0, +) / Double(readings.count)
                snapshot.cpu.system = readings.map(\.system).reduce(0, +) / Double(readings.count)
                snapshot.cpu.user = readings.map(\.user).reduce(0, +) / Double(readings.count)
                snapshot.cpu.cores = readings.map(\.usage)
            }
        }
        previousTicks = current
        let memory = ms_memory()
        if memory.valid {
            snapshot.memory.total = Double(memory.total)
            // Activity Monitor-style physical usage: active + inactive + wired + compressor,
            // excluding reclaimable file-backed and purgeable pages.
            let occupied = Double(memory.active) + Double(memory.inactive) + Double(memory.wired) + Double(memory.compressed)
            let reclaimable = Double(memory.purgeable) + Double(memory.external)
            snapshot.memory.used = min(Double(memory.total), max(0, occupied - reclaimable))
            snapshot.memory.wired = Double(memory.wired)
            snapshot.memory.compressed = Double(memory.compressed)
            snapshot.memory.app = max(0, snapshot.memory.used - snapshot.memory.wired - snapshot.memory.compressed)
            snapshot.memory.cached = Double(memory.external) + Double(memory.purgeable)
            snapshot.memory.swapUsed = Double(memory.swapUsed)
            snapshot.memory.swapTotal = Double(memory.swapTotal)
            snapshot.memory.pressure = Int(memory.pressure)
        }
        let battery = ms_battery()
        snapshot.battery.present = battery.present
        snapshot.battery.charging = battery.charging
        snapshot.battery.external = battery.external
        snapshot.battery.percentage = max(0, min(100, battery.percentage))
        snapshot.battery.health = battery.health >= 0 ? battery.health : nil
        snapshot.battery.temperature = battery.temperature > 0 && battery.temperature < 100 ? battery.temperature : nil
        snapshot.battery.voltage = battery.voltage > 0 ? battery.voltage : nil
        snapshot.battery.amperage = battery.amperage == -1 ? nil : battery.amperage
        snapshot.battery.cycles = Int(battery.cycles)
        snapshot.battery.currentCapacity = Int(battery.currentCapacity)
        snapshot.battery.maxCapacity = Int(battery.maxCapacity)
        snapshot.battery.designCapacity = Int(battery.designCapacity)
        snapshot.battery.minutes = battery.minutes > 0 && battery.minutes < 6000 ? Int(battery.minutes) : nil
        let gpu = ms_gpu_usage()
        snapshot.gpu = gpu >= 0 ? gpu : nil
        let network = ms_network()
        let now = ProcessInfo.processInfo.systemUptime
        if network.valid {
            let received = Double(network.received), sent = Double(network.sent)
            snapshot.network.received = received; snapshot.network.sent = sent
            if let previous = previousNetwork {
                snapshot.network.download = MetricMath.rate(previous: previous.received, current: received, seconds: now - previous.time)
                snapshot.network.upload = MetricMath.rate(previous: previous.sent, current: sent, seconds: now - previous.time)
            }
            previousNetwork = (received, sent, now)
        }
        var io = [MSDiskIO](repeating: MSDiskIO(), count: 64)
        let ioCount = Int(ms_disk_io(&io, Int32(io.count)))
        snapshot.diskIO = io.prefix(ioCount).map { item in
            var name = item.name
            let id = withUnsafePointer(to: &name) { $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) } }
            let read = Double(item.read), written = Double(item.written)
            let old = previousDiskIO[id]
            previousDiskIO[id] = (read, written, now)
            return DiskIOReading(id: id, read: read, written: written,
                                 readRate: old.flatMap { MetricMath.rate(previous: $0.read, current: read, seconds: now - $0.time) },
                                 writeRate: old.flatMap { MetricMath.rate(previous: $0.written, current: written, seconds: now - $0.time) })
        }
        var temperatures = [MSTemperature](repeating: MSTemperature(), count: 512)
        let count = Int(ms_temperatures(&temperatures, Int32(temperatures.count)))
        snapshot.temperatures = temperatures.prefix(count).map { item in
            var key = item.key
            let name = withUnsafePointer(to: &key) { $0.withMemoryRebound(to: CChar.self, capacity: 5) { String(cString: $0) } }
            return TemperatureReading(key: name, value: item.value)
        }.sorted { $0.key < $1.key }
        if snapshot.battery.present && snapshot.battery.temperature == nil {
            let batterySensors = snapshot.temperatures.filter { ["TB0T", "TB1T", "TB2T", "TB3T"].contains($0.key) }
            if !batterySensors.isEmpty { snapshot.battery.temperature = batterySensors.map(\.value).reduce(0, +) / Double(batterySensors.count) }
        }
        var fans = [MSFan](repeating: MSFan(), count: 16)
        let fanCount = Int(ms_fans(&fans, Int32(fans.count)))
        snapshot.fans = fans.prefix(fanCount).enumerated().map { idx, fan in
            FanReading(
                id: Int(fan.index),
                displayIndex: idx + 1,
                current: fan.current,
                minimum: fan.minimum.isFinite ? fan.minimum : nil,
                maximum: fan.maximum.isFinite ? fan.maximum : nil
            )
        }
        if tick % 4 == 0 { processes = readProcesses() }
        if tick % 10 == 0 { disks = readDisks() }
        snapshot.processes = processes
        snapshot.disks = disks
        tick += 1
        return snapshot
    }
    
    private func readProcesses() -> [ProcessReading] {
        guard let text = SystemCommand.text("/bin/ps", ["-axo", "pid=,pcpu=,rss=,comm="]) else { return [] }
        return text.split(separator: "\n").compactMap { line -> ProcessReading? in
            let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4, let pid = Int(parts[0]), let cpu = Double(parts[1]), let rss = Double(parts[2]) else { return nil }
            let name = URL(fileURLWithPath: String(parts[3])).lastPathComponent
            return ProcessReading(id: pid, name: name, cpu: cpu, memory: rss * 1024)
        }.sorted { $0.cpu > $1.cpu }
    }
    
    private func readDisks() -> [DiskReading] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeLocalizedFormatDescriptionKey, .volumeIsInternalKey]
        let fm = FileManager.default
        var urls = [URL(fileURLWithPath: NSHomeDirectory())]
        urls += (fm.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []).filter { $0.path.hasPrefix("/Volumes/") }
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacity, total > 0 else { return nil }
            return DiskReading(id: url.path, name: values.volumeName ?? "Macintosh HD", total: Double(total), free: Double(free), filesystem: values.volumeLocalizedFormatDescription ?? "APFS")
        }
    }
    
    private static func resolveMarketingModelName(modelID: String, serial: String?, fallback: String) -> String {
        // 1. Apple Silicon IODeviceTree:/product -> product-name
        let productEntry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if productEntry != 0 {
            defer { IOObjectRelease(productEntry) }
            if let prop = IORegistryEntryCreateCFProperty(productEntry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                if let str = prop as? String {
                    let clean = str.trimmingCharacters(in: CharacterSet(charactersIn: "\0 \n\r\t"))
                    if !clean.isEmpty { return clean }
                }
                if let data = prop as? Data, let str = String(data: data, encoding: .utf8) {
                    let clean = str.trimmingCharacters(in: CharacterSet(charactersIn: "\0 \n\r\t"))
                    if !clean.isEmpty { return clean }
                }
            }
        }

        // 2. macOS SystemProfiler.plist -> совпадение строго по последним 4 символам серийного номера текущего Mac
        if let serial = serial, serial.count >= 4 {
            let suffix4 = String(serial.suffix(4)).uppercased()
            let plistURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.apple.SystemProfiler.plist")
            if let dict = NSDictionary(contentsOf: plistURL),
               let cpuNames = dict["CPU Names"] as? [String: String] {
                for (k, v) in cpuNames {
                    if k.uppercased().hasPrefix(suffix4) {
                        let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty { return clean }
                    }
                }
            }
        }

        // 3. Системный справочник macOS SIMachineAttributes.plist
        let siPlist = "/System/Library/PrivateFrameworks/ServerInformation.framework/Versions/A/Resources/en.lproj/SIMachineAttributes.plist"
        if let siDict = NSDictionary(contentsOfFile: siPlist),
           let entry = siDict[modelID] as? [String: Any],
           let localizable = entry["_LOCALIZABLE_"] as? [String: Any],
           let marketing = localizable["marketingModel"] as? String,
           !marketing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return marketing.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 4. Полная база моделей Mac и Hackintosh SMBIOS (2006–2026)
        let knownModels: [String: String] = [
            "iMac4,1": "iMac 17-Inch (Early 2006)", "iMac4,2": "iMac 17-Inch (Mid 2006)",
            "iMac5,1": "iMac 17-Inch (Late 2006)", "iMac5,2": "iMac 17-Inch (Late 2006)",
            "iMac6,1": "iMac (24-inch, Late 2006)", "iMac7,1": "iMac (Mid 2007)",
            "iMac8,1": "iMac (Early 2008)", "iMac9,1": "iMac (Mid 2009)", "iMac10,1": "iMac (Late 2009)",
            "iMac11,1": "iMac (27-inch, Late 2009)", "iMac11,2": "iMac (21.5-inch, Mid 2010)",
            "iMac11,3": "iMac (27-inch, Mid 2010)", "iMac12,1": "iMac (21.5-inch, Mid 2011)",
            "iMac12,2": "iMac (27-inch, Mid 2011)", "iMac13,1": "iMac (21.5-inch, Late 2012)",
            "iMac13,2": "iMac (27-inch, Late 2012)", "iMac13,3": "iMac (21.5-inch, Early 2013)",
            "iMac14,1": "iMac (21.5-inch, Late 2013)", "iMac14,2": "iMac (27-inch, Late 2013)",
            "iMac14,3": "iMac (21.5-inch, Late 2013)", "iMac14,4": "iMac (21.5-inch, Mid 2014)",
            "iMac15,1": "iMac (Retina 5K, Late 2014)", "iMac16,1": "iMac (21.5-inch, Late 2015)",
            "iMac16,2": "iMac (Retina 4K, 21.5-inch, Late 2015)", "iMac17,1": "iMac (Retina 5K, 27-inch, Late 2015)",
            "iMac18,1": "iMac (21.5-inch, 2017)", "iMac18,2": "iMac (Retina 4K, 21.5-inch, 2017)",
            "iMac18,3": "iMac (Retina 5K, 27-inch, 2017)", "iMac19,1": "iMac (Retina 5K, 27-inch, 2019)",
            "iMac19,2": "iMac (Retina 4K, 21.5-inch, 2019)", "iMac19,3": "iMac (Retina 4K, 21.5-inch, 2019)",
            "iMac20,1": "iMac (Retina 5K, 2020)", "iMac20,2": "iMac (Retina 5K, 2020)",
            "iMac21,1": "iMac (24-inch, M1, 2021)", "iMac21,2": "iMac (24-inch, M1, 2021)",
            "Mac15,4": "iMac (24-inch, M3, 2023)", "Mac15,5": "iMac (24-inch, M3, 2023)",
            "Mac16,2": "iMac (24-inch, M4, 2024)", "Mac16,3": "iMac (24-inch, M4, 2024)",
            "iMacPro1,1": "iMac Pro (2017)",
            "Macmini1,1": "Mac mini (Early 2006)", "Macmini2,1": "Mac mini (Late 2006)",
            "Macmini3,1": "Mac mini (Early 2009)", "Macmini4,1": "Mac mini (Mid 2010)",
            "Macmini5,1": "Mac mini (Mid 2011)", "Macmini5,2": "Mac mini (Mid 2011)", "Macmini5,3": "Mac mini (Mid 2011)",
            "Macmini6,1": "Mac mini (Late 2012)", "Macmini6,2": "Mac mini Server (Late 2012)",
            "Macmini7,1": "Mac mini (Late 2014)", "Macmini8,1": "Mac mini (Late 2018)",
            "Macmini9,1": "Mac mini (M1, 2020)", "Mac14,3": "Mac mini (M2, 2023)",
            "Mac14,12": "Mac mini (M2 Pro, 2023)", "Mac16,10": "Mac mini (M4, 2024)", "Mac16,11": "Mac mini (M4 Pro, 2024)",
            "MacPro1,1": "Mac Pro (2006)", "MacPro2,1": "Mac Pro (2007)", "MacPro3,1": "Mac Pro (2008)",
            "MacPro4,1": "Mac Pro (2009)", "MacPro5,1": "Mac Pro (2010-2012)",
            "MacPro6,1": "Mac Pro (Late 2013)", "MacPro7,1": "Mac Pro (2019)", "Mac14,8": "Mac Pro (2023)",
            "Mac13,1": "Mac Studio (M1 Max, 2022)", "Mac13,2": "Mac Studio (M1 Ultra, 2022)",
            "Mac14,13": "Mac Studio (M2 Max, 2023)", "Mac14,14": "Mac Studio (M2 Ultra, 2023)",
            "Mac15,14": "Mac Studio (M3 Ultra, 2025)", "Mac16,9": "Mac Studio (M4 Max, 2025)",
            "MacBook8,1": "MacBook (Early 2015)", "MacBook9,1": "MacBook (Early 2016)", "MacBook10,1": "MacBook (Mid 2017)",
            "MacBookAir7,1": "MacBook Air (11-inch, Early 2015)", "MacBookAir7,2": "MacBook Air (13-inch, 2015-2017)",
            "MacBookAir8,1": "MacBook Air (13-inch, Late 2018)", "MacBookAir8,2": "MacBook Air (13-inch, 2019)",
            "MacBookAir9,1": "MacBook Air (13-inch, 2020)", "MacBookAir10,1": "MacBook Air (13-inch, M1, 2020)",
            "Mac14,2": "MacBook Air (13-inch, M2, 2022)", "Mac14,15": "MacBook Air (15-inch, M2, 2023)",
            "Mac15,12": "MacBook Air (13-inch, M3, 2024)", "Mac15,13": "MacBook Air (15-inch, M3, 2024)",
            "Mac16,12": "MacBook Air (13-inch, M4, 2025)", "Mac16,13": "MacBook Air (15-inch, M4, 2025)",
            "Mac17,3": "MacBook Air (13-inch, M5, 2026)", "Mac17,4": "MacBook Air (15-inch, M5, 2026)",
            "MacBookPro11,4": "MacBook Pro (Retina, 15-inch, Mid 2015)", "MacBookPro11,5": "MacBook Pro (Retina, 15-inch, Mid 2015)",
            "MacBookPro13,1": "MacBook Pro (13-inch, 2016)", "MacBookPro13,2": "MacBook Pro (13-inch, 2016)", "MacBookPro13,3": "MacBook Pro (15-inch, 2016)",
            "MacBookPro14,1": "MacBook Pro (13-inch, 2017)", "MacBookPro14,2": "MacBook Pro (13-inch, 2017)", "MacBookPro14,3": "MacBook Pro (15-inch, 2017)",
            "MacBookPro15,1": "MacBook Pro (15-inch, 2018-2019)", "MacBookPro15,2": "MacBook Pro (13-inch, 2018-2019)",
            "MacBookPro15,3": "MacBook Pro (15-inch, 2019)", "MacBookPro15,4": "MacBook Pro (13-inch, 2019)",
            "MacBookPro16,1": "MacBook Pro (16-inch, 2019)", "MacBookPro16,2": "MacBook Pro (13-inch, 2020)",
            "MacBookPro16,3": "MacBook Pro (13-inch, 2020)", "MacBookPro16,4": "MacBook Pro (16-inch, 2019)",
            "MacBookPro17,1": "MacBook Pro (13-inch, M1, 2020)", "Mac14,7": "MacBook Pro (13-inch, M2, 2022)",
            "MacBookPro18,1": "MacBook Pro (16-inch, 2021)", "MacBookPro18,2": "MacBook Pro (16-inch, 2021)",
            "MacBookPro18,3": "MacBook Pro (14-inch, 2021)", "MacBookPro18,4": "MacBook Pro (14-inch, 2021)",
            "Mac14,5": "MacBook Pro (14-inch, 2023)", "Mac14,6": "MacBook Pro (16-inch, 2023)",
            "Mac14,9": "MacBook Pro (14-inch, 2023)", "Mac14,10": "MacBook Pro (16-inch, 2023)",
            "Mac15,3": "MacBook Pro (14-inch, M3, Late 2023)", "Mac15,6": "MacBook Pro (14-inch, M3 Pro, Late 2023)",
            "Mac15,7": "MacBook Pro (16-inch, M3 Pro, Late 2023)", "Mac15,8": "MacBook Pro (14-inch, M3 Max, Late 2023)",
            "Mac15,9": "MacBook Pro (16-inch, M3 Max, Late 2023)", "Mac15,10": "MacBook Pro (14-inch, M3 Max, Late 2023)",
            "Mac15,11": "MacBook Pro (16-inch, M3 Max, Late 2023)", "Mac16,1": "MacBook Pro (14-inch, Nov 2024)",
            "Mac16,5": "MacBook Pro (16-inch, Nov 2024)", "Mac16,6": "MacBook Pro (14-inch, Nov 2024)",
            "Mac16,7": "MacBook Pro (16-inch, Nov 2024)", "Mac16,8": "MacBook Pro (14-inch, Nov 2024)",
            "Mac17,2": "MacBook Pro (14-inch, M5, 2025)", "Mac17,6": "MacBook Pro (16-inch, M5 Max, 2026)",
            "Mac17,7": "MacBook Pro (14-inch, M5 Max, 2026)", "Mac17,8": "MacBook Pro (16-inch, M5 Pro, 2026)",
            "Mac17,9": "MacBook Pro (14-inch, M5 Pro, 2026)"
        ]
        if let mapped = knownModels[modelID] {
            return mapped
        }

        return fallback
    }

    private func sysString(_ key: String) -> String? {
        var buffer = [CChar](repeating: 0, count: 512)
        return ms_sysctl_string(key, &buffer, 512) > 0 ? String(cString: buffer) : nil
    }
}


