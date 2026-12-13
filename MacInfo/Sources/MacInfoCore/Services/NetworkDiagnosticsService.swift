import AppKit
import Combine
import Foundation

enum DNSPreset: String, CaseIterable, Identifiable {
    case dhcp = "DHCP"
    case cloudflare = "1.1.1.1"
    case google = "8.8.8.8"
    case adguard = "94.140.14.14"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dhcp: return L("Авто (DHCP)")
        case .cloudflare: return "Cloudflare (1.1.1.1)"
        case .google: return "Google (8.8.8.8)"
        case .adguard: return "AdGuard (94.140.14.14)"
        }
    }

    var servers: [String] {
        switch self {
        case .dhcp: return ["Empty"]
        case .cloudflare: return ["1.1.1.1", "1.0.0.1"]
        case .google: return ["8.8.8.8", "8.8.4.4"]
        case .adguard: return ["94.140.14.14", "94.140.15.15"]
        }
    }
}

@MainActor
final class NetworkDiagnosticsService: ObservableObject {
    @Published var routerIP: String = "—"
    @Published var internetPingMs: Double?
    @Published var routerPingMs: Double?
    @Published var jitterMs: Double = 0
    @Published var packetLossPercent: Double = 0
    @Published var pingHistory: [MetricPoint] = []

    @Published var activeServiceName: String = ""
    @Published var activeDNSPreset: DNSPreset = .dhcp
    @Published var isApplyingDNS: Bool = false
    @Published var statusMessage: String?

    private var timer: Timer?
    private var totalPings = 0
    private var lostPings = 0

    func start(routerIP: String) {
        if !routerIP.isEmpty && routerIP != "—" {
            self.routerIP = routerIP
        }
        refreshServiceAndDNS()
        measureOnce()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.measureOnce()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func updateRouter(_ ip: String) {
        if !ip.isEmpty && ip != "—" && ip != routerIP {
            routerIP = ip
        }
    }

    func measureOnce() {
        let gw = routerIP
        Task {
            async let inet = Task.detached(priority: .utility) { Self.pingHost("1.1.1.1") }.value
            async let local = Task.detached(priority: .utility) {
                (gw != "—" && !gw.isEmpty) ? Self.pingHost(gw) : nil
            }.value

            let inetMs = await inet
            let gwMs = await local

            self.totalPings += 1
            if let ms = inetMs {
                if let prev = self.internetPingMs {
                    self.jitterMs = abs(ms - prev)
                }
                self.internetPingMs = ms
                self.pingHistory.append(MetricPoint(date: Date(), value: ms))
                if self.pingHistory.count > 40 {
                    self.pingHistory.removeFirst(self.pingHistory.count - 40)
                }
            } else {
                self.lostPings += 1
                self.internetPingMs = nil
            }
            self.routerPingMs = gwMs
            self.packetLossPercent = self.totalPings > 0 ? (Double(self.lostPings) / Double(self.totalPings)) * 100 : 0
        }
    }

    func refreshServiceAndDNS() {
        Task {
            let info = await Task.detached(priority: .utility) {
                Self.detectActiveNetworkService()
            }.value
            self.activeServiceName = info.service
            self.activeDNSPreset = info.preset
        }
    }

    func applyDNS(_ preset: DNSPreset) {
        guard !activeServiceName.isEmpty, !isApplyingDNS else { return }
        isApplyingDNS = true
        statusMessage = nil
        let service = activeServiceName
        let args = preset.servers.joined(separator: " ")

        Task {
            let ok = await Task.detached(priority: .userInitiated) {
                let cmd = "/usr/sbin/networksetup -setdnsservers '\(service)' \(args)"
                let script = "do shell script \"\(cmd)\" with administrator privileges"
                return Self.runAppleScript(script)
            }.value
            self.isApplyingDNS = false
            if ok {
                self.activeDNSPreset = preset
                self.statusMessage = L("DNS обновлён")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    self.statusMessage = nil
                }
            }
        }
    }

    func flushDNSCache() {
        guard !isApplyingDNS else { return }
        isApplyingDNS = true
        statusMessage = nil
        Task {
            let ok = await Task.detached(priority: .userInitiated) {
                let script = "do shell script \"/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder\" with administrator privileges"
                return Self.runAppleScript(script)
            }.value
            self.isApplyingDNS = false
            if ok {
                self.statusMessage = L("DNS-кэш очищен")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    self.statusMessage = nil
                }
            }
        }
    }

    nonisolated static func fetchWiFiPassword(ssid: String) -> String? {
        guard !ssid.isEmpty else { return nil }
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        proc.arguments = ["find-generic-password", "-D", "AirPort network password", "-a", ssid, "-w"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        let pw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (pw?.isEmpty == false) ? pw : nil
    }

    nonisolated private static func pingHost(_ host: String) -> Double? {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/sbin/ping")
        proc.arguments = ["-c", "1", "-W", "1000", host]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["LC_ALL"] = "C"
        env["LANG"] = "en_US.UTF-8"
        proc.environment = env
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let out = String(data: data, encoding: .utf8),
              let range = out.range(of: #"time=([0-9.]+)"#, options: .regularExpression) else {
            return nil
        }
        let num = out[range].replacingOccurrences(of: "time=", with: "")
        return Double(num)
    }

    nonisolated private static func detectActiveNetworkService() -> (service: String, preset: DNSPreset) {
        let routeOut = run("/sbin/route -n get default 2>/dev/null")
        var bsd = ""
        for line in routeOut.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("interface:") {
                bsd = trimmed.replacingOccurrences(of: "interface:", with: "").trimmingCharacters(in: .whitespaces)
                break
            }
        }
        guard !bsd.isEmpty else { return ("", .dhcp) }

        let orderOut = run("/usr/sbin/networksetup -listnetworkserviceorder")
        var serviceName = ""
        let lines = orderOut.components(separatedBy: .newlines)
        for (idx, line) in lines.enumerated() where line.contains("Device: \(bsd)") {
            if idx > 0 {
                let prev = lines[idx - 1]
                if let r = prev.range(of: #"^\(\d+\)\s+"#, options: .regularExpression) {
                    serviceName = String(prev[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
            }
            break
        }
        guard !serviceName.isEmpty else { return ("", .dhcp) }

        let dnsOut = run("/usr/sbin/networksetup -getdnsservers '\(serviceName)'").trimmingCharacters(in: .whitespacesAndNewlines)
        let preset: DNSPreset
        if dnsOut.contains("1.1.1.1") { preset = .cloudflare }
        else if dnsOut.contains("8.8.8.8") { preset = .google }
        else if dnsOut.contains("94.140.14.14") { preset = .adguard }
        else { preset = .dhcp }

        return (serviceName, preset)
    }

    nonisolated private static func run(_ cmd: String) -> String {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-c", cmd]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["LC_ALL"] = "C"
        env["LANG"] = "en_US.UTF-8"
        proc.environment = env
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    nonisolated private static func runAppleScript(_ script: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return false }
        proc.waitUntilExit()
        return proc.terminationStatus == 0
    }
}
