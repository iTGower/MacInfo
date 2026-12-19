import Foundation
import Combine
import AppKit
import LocalAuthentication

enum SecurityIssueKind: String, Codable {
    case brokenSignature
    case quarantined
    case unsignedApp
    case suspiciousLaunchAgent
    case hiddenExecutable

    var badgeKey: String {
        switch self {
        case .brokenSignature: return "Повреждённая подпись"
        case .quarantined: return "Карантин Gatekeeper"
        case .unsignedApp: return "Без подписи"
        case .suspiciousLaunchAgent: return "Подозрительный автозапуск"
        case .hiddenExecutable: return "Скрытый исполняемый файл"
        }
    }

    var isHealCandidate: Bool {
        switch self {
        case .brokenSignature, .quarantined, .unsignedApp: return true
        case .suspiciousLaunchAgent, .hiddenExecutable: return false
        }
    }
}

struct QuarantinedEntry: Codable, Identifiable, Equatable {
    let id: String
    let originalName: String
    let originalPath: String
    let quarantinedFileName: String
    let date: Date
}

struct SecurityFinding: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let kind: SecurityIssueKind
    let detail: String
    let arch: String?
}

@MainActor
final class SecurityScanner: ObservableObject {
    static let shared = SecurityScanner()

    @Published var findings: [SecurityFinding] = []
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var availableIdentities: [String] = ["Ad-Hoc (-)"]
    @Published var isGatekeeperEnabled: Bool = true
    @Published var quarantinedItems: [QuarantinedEntry] = []

    private let whitelistKey = "macinfo_security_whitelist_v1"

    private init() {
        reloadIdentities()
        refreshGatekeeperStatus()
        reloadQuarantine()
        loadWhitelist()
    }

    @Published var whitelistedPaths: [String] = []

    func reloadIdentities() {
        let showDev = UserDefaults.standard.bool(forKey: "macinfo_sec_show_dev_certs")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        proc.arguments = ["find-identity", "-p", "codesigning", "-v"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        var list = ["Ad-Hoc (-)"]
        if (try? proc.run()) != nil {
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let out = String(data: data, encoding: .utf8) {
                for line in out.split(separator: "\n") {
                    let parts = line.split(separator: "\"")
                    guard parts.count >= 2 else { continue }
                    let ident = String(parts[1])
                    if !showDev && ident.hasPrefix("Apple Development") { continue }
                    list.append(ident)
                }
            }
        }
        availableIdentities = list
    }

    func refreshGatekeeperStatus() {
        Task.detached(priority: .utility) {
            let enabled = Self.checkGatekeeperEnabled()
            await MainActor.run { SecurityScanner.shared.isGatekeeperEnabled = enabled }
        }
    }

    func toggleGatekeeper(enable: Bool) {
        let flag = enable ? "--global-enable" : "--global-disable"
        Task.detached(priority: .userInitiated) {
            let ok = Self.runAdminShell("/usr/sbin/spctl \(flag)")
            let current = Self.checkGatekeeperEnabled()
            await MainActor.run {
                SecurityScanner.shared.isGatekeeperEnabled = current
                if ok && !enable, #available(macOS 14.0, *),
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    nonisolated private static func normalizePath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private func loadWhitelist() {
        let saved = UserDefaults.standard.stringArray(forKey: whitelistKey) ?? []
        whitelistedPaths = Array(Set(saved.map(Self.normalizePath))).sorted()
    }

    private func saveWhitelist(_ list: [String]) {
        let normalized = Array(Set(list.map(Self.normalizePath))).sorted()
        whitelistedPaths = normalized
        UserDefaults.standard.set(normalized, forKey: whitelistKey)
    }

    func trust(_ item: SecurityFinding) {
        var list = whitelistedPaths
        list.append(Self.normalizePath(item.url.path))
        saveWhitelist(list)
        findings.removeAll { $0.id == item.id }
    }

    func removeFromWhitelist(_ path: String) {
        let norm = Self.normalizePath(path)
        var list = whitelistedPaths
        list.removeAll { Self.normalizePath($0) == norm }
        saveWhitelist(list)
        startScan()
    }

    func resetWhitelist() {
        saveWhitelist([])
        startScan()
    }

    func startScan() {
        guard !isScanning else { return }
        isScanning = true
        let allowed = Set(whitelistedPaths.map(Self.normalizePath))
        Task.detached(priority: .userInitiated) {
            let results = Self.performFullAudit(whitelisted: allowed)
            await MainActor.run {
                SecurityScanner.shared.findings = results
                SecurityScanner.shared.isScanning = false
                SecurityScanner.shared.hasScanned = true
            }
        }
    }

    func unquarantineOnly(_ item: SecurityFinding) {
        let targetURL = item.url
        let itemID = item.id
        Task.detached(priority: .userInitiated) {
            Self.removeQuarantineRecursively(at: targetURL)
            if Self.hasQuarantineAttribute(at: targetURL.path) {
                let esc = targetURL.path.replacingOccurrences(of: "'", with: "'\\''")
                _ = Self.runAdminShell("/usr/bin/xattr -cr '\(esc)'")
            }
            let clean = !Self.hasQuarantineAttribute(at: targetURL.path)
            await MainActor.run {
                if clean { SecurityScanner.shared.findings.removeAll { $0.id == itemID } }
            }
        }
    }

    func heal(_ item: SecurityFinding) {
        let targetURL = item.url
        let itemID = item.id
        let identity = UserDefaults.standard.string(forKey: "macinfo_sec_codesign_identity") ?? "Ad-Hoc (-)"
        let profile = UserDefaults.standard.string(forKey: "macinfo_sec_notary_profile") ?? ""
        Task.detached(priority: .userInitiated) {
            let ok = Self.healBundleOrFile(at: targetURL, identity: identity, notaryProfile: profile)
            await MainActor.run {
                if ok { SecurityScanner.shared.findings.removeAll { $0.id == itemID } }
            }
        }
    }

    var quarantineDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/MacInfo_Quarantine", isDirectory: true)
    }

    private var quarantineManifestURL: URL {
        quarantineDirectory.appendingPathComponent("manifest.json")
    }

    func reloadQuarantine() {
        let fm = FileManager.default
        let dir = quarantineDirectory
        guard let data = try? Data(contentsOf: quarantineManifestURL),
              let entries = try? JSONDecoder().decode([QuarantinedEntry].self, from: data) else {
            quarantinedItems = []
            return
        }
        let valid = entries.filter { fm.fileExists(atPath: dir.appendingPathComponent($0.quarantinedFileName).path) }
        quarantinedItems = valid
        if valid.count != entries.count {
            saveQuarantineManifest(valid)
        }
    }

    private func saveQuarantineManifest(_ entries: [QuarantinedEntry]) {
        try? FileManager.default.createDirectory(at: quarantineDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: quarantineManifestURL, options: .atomic)
        }
    }

    func moveToQuarantine(_ item: SecurityFinding) {
        let fm = FileManager.default
        let qDir = quarantineDirectory
        try? fm.createDirectory(at: qDir, withIntermediateDirectories: true)
        let storedName = "\(Int(Date().timeIntervalSince1970))_\(item.url.lastPathComponent)"
        let dest = qDir.appendingPathComponent(storedName)
        if (try? fm.moveItem(at: item.url, to: dest)) != nil {
            try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dest.path)
            let entry = QuarantinedEntry(
                id: UUID().uuidString,
                originalName: item.name,
                originalPath: item.url.path,
                quarantinedFileName: storedName,
                date: Date()
            )
            var list = quarantinedItems
            list.insert(entry, at: 0)
            quarantinedItems = list
            saveQuarantineManifest(list)
            findings.removeAll { $0.id == item.id }
        }
    }

    func restoreFromQuarantine(_ entry: QuarantinedEntry) {
        let fm = FileManager.default
        let src = quarantineDirectory.appendingPathComponent(entry.quarantinedFileName)
        let dst = URL(fileURLWithPath: entry.originalPath)

        // Возвращаем права доступа рекурсивно перед перемещением
        let chmodProc = Process()
        chmodProc.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmodProc.arguments = ["-R", "u+rwX,go+rX", src.path]
        try? chmodProc.run()
        chmodProc.waitUntilExit()

        try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dst.path) {
            try? fm.removeItem(at: dst)
        }

        if (try? fm.moveItem(at: src, to: dst)) != nil {
            var list = quarantinedItems
            list.removeAll { $0.id == entry.id }
            quarantinedItems = list
            saveQuarantineManifest(list)
            startScan()
        }
    }

    func deleteFromQuarantine(_ entry: QuarantinedEntry) {
        let src = quarantineDirectory.appendingPathComponent(entry.quarantinedFileName)
        let entryID = entry.id
        confirmDeletionWithAuth(itemName: entry.originalName) {
            let chmodProc = Process()
            chmodProc.executableURL = URL(fileURLWithPath: "/bin/chmod")
            chmodProc.arguments = ["-R", "u+rwX", src.path]
            try? chmodProc.run()
            chmodProc.waitUntilExit()

            NSWorkspace.shared.recycle([src]) { _, _ in
                Task { @MainActor in
                    var list = SecurityScanner.shared.quarantinedItems
                    list.removeAll { $0.id == entryID }
                    SecurityScanner.shared.quarantinedItems = list
                    SecurityScanner.shared.saveQuarantineManifest(list)
                }
            }
        }
    }

    func openQuarantineFolder() {
        try? FileManager.default.createDirectory(at: quarantineDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(quarantineDirectory)
    }

    private func confirmDeletionWithAuth(itemName: String, onConfirmed: @escaping @MainActor () -> Void) {
        let context = LAContext()
        let reason = String(format: NSLocalizedString("Подтвердите удаление: %@", comment: ""), itemName)
        var authError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                if success {
                    Task { @MainActor in
                        onConfirmed()
                    }
                }
            }
        } else {
            onConfirmed()
        }
    }

    func moveToTrash(_ item: SecurityFinding) {
        let findingID = item.id
        let targetURL = item.url
        confirmDeletionWithAuth(itemName: item.name) {
            NSWorkspace.shared.recycle([targetURL]) { _, error in
                if error == nil {
                    Task { @MainActor in
                        SecurityScanner.shared.findings.removeAll { $0.id == findingID }
                    }
                }
            }
        }
    }

    func revealInFinder(_ item: SecurityFinding) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    nonisolated private static func performFullAudit(whitelisted: Set<String>) -> [SecurityFinding] {
        var out: [SecurityFinding] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let selfPath = Bundle.main.bundleURL.path

        for dir in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for url in items where url.pathExtension.lowercased() == "app" {
                let path = url.path
                if path == selfPath || whitelisted.contains(normalizePath(path)) { continue }
                let name = fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
                let arch = architectureLabel(for: url)
                let hasQ = hasQuarantineAttribute(at: path)
                switch verifyCodeSign(at: path) {
                case .broken(let reason):
                    out.append(SecurityFinding(id: "sig:\(path)", name: name, url: url, kind: .brokenSignature, detail: reason, arch: arch))
                case .unsigned:
                    out.append(SecurityFinding(id: "unsign:\(path)", name: name, url: url, kind: .unsignedApp, detail: hasQ ? "com.apple.quarantine" : "Unsigned", arch: arch))
                case .valid:
                    if hasQ {
                        out.append(SecurityFinding(id: "quar:\(path)", name: name, url: url, kind: .quarantined, detail: "com.apple.quarantine", arch: arch))
                    }
                }
            }
        }

        let launchDirs = [
            home.appendingPathComponent("Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchDaemons")
        ]
        for dir in launchDirs {
            let plists = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for plistURL in plists where plistURL.pathExtension.lowercased() == "plist" {
                let path = plistURL.path
                if whitelisted.contains(normalizePath(path)) { continue }
                let bid = plistURL.deletingPathExtension().lastPathComponent
                if bid.hasPrefix("com.apple.") || bid.hasPrefix("com.opusiT.MacInfo") { continue }
                guard let data = try? Data(contentsOf: plistURL),
                      let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
                let execPath = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.first ?? ""
                guard !execPath.isEmpty else { continue }
                let lowerExec = execPath.lowercased()
                let suspiciousPath = lowerExec.contains("/users/shared/") || lowerExec.hasPrefix("/tmp/") || lowerExec.hasPrefix("/var/tmp/")
                    || execPath.split(separator: "/").contains(where: { $0.hasPrefix(".") })
                var badExec = false
                if fm.fileExists(atPath: execPath) {
                    if case .broken = verifyCodeSign(at: execPath) { badExec = true }
                    if case .unsigned = verifyCodeSign(at: execPath) { badExec = true }
                }
                if suspiciousPath || badExec {
                    out.append(SecurityFinding(id: "agent:\(path)", name: plistURL.lastPathComponent, url: plistURL, kind: .suspiciousLaunchAgent, detail: execPath, arch: nil))
                }
            }
        }

        for dir in [URL(fileURLWithPath: "/Users/Shared"), URL(fileURLWithPath: "/tmp"), home.appendingPathComponent(".local/bin")] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isHiddenKey])) ?? []
            for fileURL in items {
                let path = fileURL.path
                if whitelisted.contains(normalizePath(path)) { continue }
                let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isHiddenKey])
                guard vals?.isRegularFile == true else { continue }
                let isHidden = (vals?.isHidden == true) || fileURL.lastPathComponent.hasPrefix(".") || dir.lastPathComponent.hasPrefix(".")
                if isHidden && isRealMachOOrScript(at: path, ext: fileURL.pathExtension.lowercased()) {
                    out.append(SecurityFinding(id: "hidden:\(path)", name: fileURL.lastPathComponent, url: fileURL, kind: .hiddenExecutable, detail: dir.path, arch: architectureLabel(for: fileURL)))
                }
            }
        }
        return out
    }

    nonisolated private static func isRealMachOOrScript(at path: String, ext: String) -> Bool {
        if Set(["sh", "command", "py", "scpt", "pl", "rb", "zsh", "bash"]).contains(ext) { return true }
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        let header = fh.readData(ofLength: 4)
        guard header.count >= 2 else { return false }
        if header[0] == 0x23 && header[1] == 0x21 { return true }
        if header.count == 4 {
            let magic = header.withUnsafeBytes { $0.load(as: UInt32.self) }
            return Set<UInt32>([0xfeedface, 0xcefaedfe, 0xfeedfacf, 0xcffaedfe, 0xcafebabe, 0xbebafeca]).contains(magic)
        }
        return false
    }

    nonisolated private static func hasQuarantineAttribute(at path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) > 0
    }

    nonisolated private static func removeQuarantineRecursively(at url: URL) {
        _ = removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let child as URL in enumerator {
                _ = removexattr(child.path, "com.apple.quarantine", XATTR_NOFOLLOW)
            }
        }
    }

    nonisolated private static func healBundleOrFile(at url: URL, identity: String, notaryProfile: String) -> Bool {
        removeQuarantineRecursively(at: url)
        guard url.pathExtension.lowercased() == "app" else { return !hasQuarantineAttribute(at: url.path) }
        let signID = (identity == "Ad-Hoc (-)" || identity == "None" || identity.isEmpty) ? "-" : identity
        let sparkle = url.appendingPathComponent("Contents/Frameworks/Sparkle.framework")
        if FileManager.default.fileExists(atPath: sparkle.path) {
            _ = runCodeSign(targetPath: sparkle.path, identity: signID, preserveEntitlements: false)
        }
        var signed = runCodeSign(targetPath: url.path, identity: signID, preserveEntitlements: true)
        if !signed {
            let escPath = url.path.replacingOccurrences(of: "'", with: "'\\''")
            let escID = signID.replacingOccurrences(of: "'", with: "'\\''")
            signed = runAdminShell("/usr/bin/xattr -cr '\(escPath)' && /usr/bin/codesign --force --deep --preserve-metadata=entitlements --sign '\(escID)' '\(escPath)'")
        }
        let prof = notaryProfile.trimmingCharacters(in: .whitespaces)
        if signed && signID != "-" && !signID.hasPrefix("Apple Development") && !prof.isEmpty {
            notarizeAndStaple(appURL: url, profile: prof)
        }
        return signed
    }

    nonisolated private static func runCodeSign(targetPath: String, identity: String, preserveEntitlements: Bool) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        var args = ["--force", "--deep"]
        if preserveEntitlements { args.append("--preserve-metadata=entitlements") }
        if identity != "-" { args.append(contentsOf: ["--options", "runtime", "--timestamp"]) }
        args.append(contentsOf: ["--sign", identity, targetPath])
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do { try proc.run(); proc.waitUntilExit(); return proc.terminationStatus == 0 } catch { return false }
    }

    nonisolated private static func notarizeAndStaple(appURL: URL, profile: String) {
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(appURL.lastPathComponent).zip")
        try? FileManager.default.removeItem(at: zipURL)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", appURL.path, zipURL.path]
        try? ditto.run(); ditto.waitUntilExit()
        let notary = Process()
        notary.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        notary.arguments = ["notarytool", "submit", zipURL.path, "--keychain-profile", profile, "--wait"]
        try? notary.run(); notary.waitUntilExit()
        if notary.terminationStatus == 0 {
            let stapler = Process()
            stapler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            stapler.arguments = ["stapler", "staple", appURL.path]
            try? stapler.run(); stapler.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: zipURL)
    }

    nonisolated private static func checkGatekeeperEnabled() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        proc.arguments = ["--status"]
        let outPipe = Pipe(); let errPipe = Pipe()
        proc.standardOutput = outPipe; proc.standardError = errPipe
        do {
            try proc.run(); proc.waitUntilExit()
            let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.lowercased() ?? ""
            let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.lowercased() ?? ""
        return out.contains("enabled") && !err.contains("disabled")
        } catch { return true }
    }
    nonisolated private static func runAdminShell(_ shellCommand: String) -> Bool {
        let esc = shellCommand.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var errDict: NSDictionary?
        if let script = NSAppleScript(source: "do shell script \"\(esc)\" with administrator privileges") {
            script.executeAndReturnError(&errDict)
            return errDict == nil
        }
        return false
    }
    private enum SignStatus { case valid, unsigned, broken(String) }
    nonisolated private static func verifyCodeSign(at path: String) -> SignStatus {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        proc.arguments = ["--verify", "--deep", "--strict", path]
        let errPipe = Pipe()
        proc.standardOutput = Pipe(); proc.standardError = errPipe
        do {
            try proc.run(); proc.waitUntilExit()
            if proc.terminationStatus == 0 { return .valid }
            let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return msg.lowercased().contains("not signed at all") ? .unsigned : .broken(msg.isEmpty ? "Invalid signature" : msg)
        } catch { return .valid }
    }
    nonisolated private static func architectureLabel(for url: URL) -> String? {
        var target = url
        if url.pathExtension.lowercased() == "app", let exec = Bundle(url: url)?.executableURL { target = exec }
        guard FileManager.default.fileExists(atPath: target.path), !target.hasDirectoryPath else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
        proc.arguments = ["-archs", target.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe; proc.standardError = Pipe()
        do {
            try proc.run(); proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let raw = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let tokens = raw.split(separator: " ").map(String.init)
            let hasIntel = tokens.contains { $0 == "x86_64" || $0 == "i386" }
            let hasArm = tokens.contains { $0 == "arm64" || $0 == "arm64e" }
            if hasIntel && hasArm { return "Universal" }
            if hasIntel { return "Intel" }
            if hasArm { return "Apple Silicon" }
            return nil
        } catch { return nil }
    }

    // MARK: - Текстовый отчёт для локального AI
    func buildAIReportSummary() -> String {
        var lines: [String] = []
        lines.append("Gatekeeper: \(isGatekeeperEnabled ? "Включён" : "Отключён")")
        lines.append("Найдено угроз/подозрительных объектов: \(findings.count)")
        for item in findings.prefix(25) {
            lines.append("- [FINDING] \(String(describing: item))")
        }
        lines.append("Элементов в карантине: \(quarantinedItems.count)")
        for q in quarantinedItems.prefix(25) {
            lines.append("- [QUARANTINE] \(String(describing: q))")
        }
        return lines.joined(separator: "\n")
    }

}
