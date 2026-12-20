import Foundation
import Observation

public struct ColibriModelOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let catalogID: String
    public let title: String
    public let subtitle: String
    public let folderName: String
    public let sizeGB: Double
    public let minRAMGB: Int

    public var localizedTitle: String { L10n.translate(title) }
    public var localizedSubtitle: String { L10n.translate(subtitle) }
}

public enum LocalAIStatus: Equatable, Sendable {
    case idle
    case downloading(progress: Double)
    case starting
    case ready
    case thinking
    case failed(String)
}

@Observable
@MainActor
public final class LocalAIService: NSObject {
    public static let shared = LocalAIService()
    
    public var status: LocalAIStatus = .idle
    public var isBusy: Bool { status == .starting || status == .thinking }
    public var selectedModelID: String {
        didSet { UserDefaults.standard.set(selectedModelID, forKey: "MacInfo.SelectedAIModel") }
    }
    public var installedModels: Set<String> = []
    public var lastResponse: String = ""
    
    private let port = 8795
    private var process: Process?
    private var idleTimer: Timer?
    private var downloadProcess: Process?
    
    public let catalog: [ColibriModelOption] = [
        ColibriModelOption(id: "bonsai-4b", catalogID: "bonsai-4b", title: "Ternary-Bonsai 4B (Быстрая)", subtitle: "Занимает ~1.5 ГБ RAM. Мгновенный старт на любых Mac (8+ ГБ)", folderName: "bonsai-4b", sizeGB: 1.2, minRAMGB: 8),
        ColibriModelOption(id: "bonsai-9b", catalogID: "bonsai-9b", title: "Ternary-Bonsai 9B (Оптимальная)", subtitle: "Занимает ~3 ГБ RAM. Лучший баланс скорости и качества (8+ ГБ)", folderName: "bonsai-9b", sizeGB: 2.6, minRAMGB: 8),
        ColibriModelOption(id: "bonsai-27b", catalogID: "bonsai-27b", title: "Ternary-Bonsai 27B", subtitle: "Занимает ~8.5 ГБ RAM. Высокая точность анализа (16+ ГБ)", folderName: "bonsai-27b", sizeGB: 7.8, minRAMGB: 16),
        ColibriModelOption(id: "qwen38-27b-iq2", catalogID: "qwen38-27b-iq2", title: "Qwen 3.8 27B (Compact IQ2)", subtitle: "Занимает ~9.5 ГБ RAM. Глубокий аудит (нужно 16–24+ ГБ RAM)", folderName: "qwen38-27b-iq2", sizeGB: 8.6, minRAMGB: 16),
        ColibriModelOption(id: "qwen4-35b-iq3", catalogID: "qwen4-35b-iq3", title: "Qwen 4 35B-A3B (MoE IQ3)", subtitle: "Активных 3B параметров. Очень быстрая на 24–32+ ГБ RAM", folderName: "qwen4-35b-iq3", sizeGB: 13.5, minRAMGB: 24),
        ColibriModelOption(id: "qwen3-coder-30b", catalogID: "qwen3-coder-30b", title: "Qwen 3 Coder 30B-A3B", subtitle: "Специалист по коду, скриптам и логам (нужно 24–32+ ГБ RAM)", folderName: "qwen3-coder-30b", sizeGB: 16.5, minRAMGB: 24),
        ColibriModelOption(id: "qwen38-27b", catalogID: "qwen38-27b", title: "Qwen 3.8 27B (Full Q4)", subtitle: "Максимальное качество плотной 27B модели (для Mac Pro/Max 32+ ГБ)", folderName: "qwen38-27b", sizeGB: 17.5, minRAMGB: 32),
        ColibriModelOption(id: "qwen36-35b", catalogID: "qwen36-35b", title: "Qwen 3.6 35B-A3B (Full)", subtitle: "Флагманская MoE-модель для MacBook Pro / Mac Studio (32+ ГБ)", folderName: "qwen36-35b", sizeGB: 20.5, minRAMGB: 32),
        ColibriModelOption(id: "qwen4-35b", catalogID: "qwen4-35b", title: "Qwen 4 35B-A3B (Full Q4)", subtitle: "Новейшая MoE-модель без потери качества (для 32–64+ ГБ RAM)", folderName: "qwen4-35b", sizeGB: 21.5, minRAMGB: 32),
        ColibriModelOption(id: "glm-5.3", catalogID: "glm-5.3", title: "GLM 5.3 (Pro)", subtitle: "Тяжёлая флагманская модель для Mac Studio (64+ ГБ RAM)", folderName: "glm-5.3", sizeGB: 38.0, minRAMGB: 64),
        ColibriModelOption(id: "deepseek-v4-flash", catalogID: "deepseek-v4-flash", title: "DeepSeek V4 Flash", subtitle: "Сверхмощная модель уровня сервера (для Mac Studio 96–128+ ГБ)", folderName: "deepseek-v4-flash", sizeGB: 58.0, minRAMGB: 96)
    ]
    
    private override init() {
        self.selectedModelID = UserDefaults.standard.string(forKey: "MacInfo.SelectedAIModel") ?? "bonsai-4b"
        super.init()
        scanInstalledModels()
    }
    
    public var selectedModel: ColibriModelOption {
        catalog.first(where: { $0.id == selectedModelID }) ?? catalog[0]
    }
    
    public var totalRAMGB: Int {
        Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
    }
    
    public var modelsFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = base.appendingPathComponent("MacInfo/AIModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    
    public func resolvedModelPath(for option: ColibriModelOption) -> String? {
        let fm = FileManager.default
        let homeModel = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("colibri-models/\(option.folderName)")
        if fm.fileExists(atPath: homeModel.appendingPathComponent("config.json").path) {
            return homeModel.path
        }
        let appModel = modelsFolder.appendingPathComponent(option.folderName)
        if fm.fileExists(atPath: appModel.appendingPathComponent("config.json").path) {
            return appModel.path
        }
        return nil
    }
    
    public func scanInstalledModels() {
        var found: Set<String> = []
        for item in catalog {
            if resolvedModelPath(for: item) != nil {
                found.insert(item.id)
            }
        }
        installedModels = found
    }
    
    private func preferredPythonPath() -> String {
        #if arch(x86_64)
        let archSubdir = "Colibri/python-x86_64/bin/python3"
        #else
        let archSubdir = "Colibri/python-arm64/bin/python3"
        #endif
        
        if let resURL = Bundle.main.resourceURL {
            let archPy = resURL.appendingPathComponent(archSubdir).path
            if FileManager.default.isExecutableFile(atPath: archPy) {
                return archPy
            }
            let legacyPy = resURL.appendingPathComponent("Colibri/python/bin/python3").path
            if FileManager.default.isExecutableFile(atPath: legacyPy) {
                return legacyPy
            }
        }
        let candidates = [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
            "/usr/bin/python3"
        ]
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? "/usr/bin/python3"
    }

    public func startDownload(_ option: ColibriModelOption) {
        selectedModelID = option.id
        status = .downloading(progress: 0.02)
        
        guard let colibriDir = Bundle.main.resourceURL?.appendingPathComponent("Colibri") else {
            status = .failed("Папка Colibri не найдена в бандле")
            return
        }
        
        let destDir = modelsFolder.appendingPathComponent(option.folderName)
        let catalogID = option.catalogID
        let pythonPath = preferredPythonPath()
        let expectedBytes = Int64(option.sizeGB * 1_000_000_000)
        
        try? FileManager.default.removeItem(at: destDir)
        
        Task.detached {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: pythonPath)
            proc.currentDirectoryURL = colibriDir.appendingPathComponent("c")
            proc.arguments = [
                "-c",
                """
                import sys, os
                sys.path.insert(0, '.')
                import setup_catalog, setup_flow
                class DummyUI:
                    def say(self, *a, **kw): pass
                    def info(self, *a, **kw): pass
                    def warn(self, *a, **kw): pass
                    def error(self, *a, **kw): pass
                    def progress(self, *a, **kw): pass
                    def __getattr__(self, name): return lambda *a, **kw: None
                entry = next((m for m in setup_catalog.CATALOG if getattr(m, 'id', '') == '\(catalogID)'), None)
                if not entry:
                    sys.exit("Модель \(catalogID) не найдена в каталоге")
                os.makedirs('\(destDir.path)', exist_ok=True)
                setup_flow.download_model(DummyUI(), entry, '\(destDir.path)')
                setup_flow.run_post_install(entry, os.getcwd(), '\(destDir.path)', DummyUI())
                """
            ]
            
            let errPipe = Pipe()
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            
            do {
                try proc.run()
                await MainActor.run { LocalAIService.shared.downloadProcess = proc }
                
                while proc.isRunning {
                    try? await Task.sleep(for: .milliseconds(500))
                    let currentBytes = Self.directorySize(url: destDir)
                    let ratio = min(0.98, max(0.02, Double(currentBytes) / Double(max(1, expectedBytes))))
                    await MainActor.run {
                        if case .downloading = LocalAIService.shared.status {
                            LocalAIService.shared.status = .downloading(progress: ratio)
                        }
                    }
                }
                
                proc.waitUntilExit()
                await MainActor.run { LocalAIService.shared.downloadProcess = nil }
                
                if proc.terminationStatus == 0 {
                    await MainActor.run {
                        LocalAIService.shared.scanInstalledModels()
                        LocalAIService.shared.status = .idle
                    }
                } else {
                    try? FileManager.default.removeItem(at: destDir)
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let lines = (String(data: errData, encoding: .utf8) ?? "")
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    let errStr = lines.last ?? "Ошибка загрузки"
                    await MainActor.run {
                        LocalAIService.shared.status = .failed(errStr)
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: destDir)
                await MainActor.run {
                    LocalAIService.shared.downloadProcess = nil
                    LocalAIService.shared.status = .failed(error.localizedDescription)
                }
            }
        }
    }

    nonisolated private static func directorySize(url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }
    
    public func cancelDownload() {
        downloadProcess?.terminate()
        downloadProcess = nil
        status = .idle
    }
    
    public func removeModel(_ option: ColibriModelOption) {
        if selectedModelID == option.id { stopEngine() }
        if let path = resolvedModelPath(for: option) {
            try? FileManager.default.removeItem(atPath: path)
        }
        scanInstalledModels()
    }
    
    private func prepareColibriWorkingDir(from bundleColibriDir: URL) -> URL {
        #if arch(x86_64)
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let targetColibri = appSupport.appendingPathComponent("MacInfo/Colibri", isDirectory: true)
        let targetCDir = targetColibri.appendingPathComponent("c", isDirectory: true)
        let bundleCDir = bundleColibriDir.appendingPathComponent("c", isDirectory: true)
        try? fm.createDirectory(at: targetCDir, withIntermediateDirectories: true)
        if let items = try? fm.contentsOfDirectory(at: bundleCDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            for item in items {
                let isFile = (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                guard isFile else { continue }
                let dest = targetCDir.appendingPathComponent(item.lastPathComponent)
                try? fm.removeItem(at: dest)
                try? fm.copyItem(at: item, to: dest)
                if item.pathExtension.isEmpty {
                    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
                }
            }
        }
        return targetColibri
        #else
        return bundleColibriDir
        #endif
    }

    public func startEngineIfNeeded() async throws {
        resetIdleTimer()
        if let proc = process, proc.isRunning { return }
        
        guard let colibriDir = Bundle.main.resourceURL?.appendingPathComponent("Colibri") else {
            status = .failed("Папка Colibri не найдена в бандле")
            return
        }
        
        let workingDir = prepareColibriWorkingDir(from: colibriDir)
        let launcherScript = workingDir.appendingPathComponent("c/coli")
        guard FileManager.default.fileExists(atPath: launcherScript.path) else {
            status = .failed(L10n.translate("Скрипт c/coli отсутствует в бандле"))
            return
        }
        
        guard let targetModelPath = resolvedModelPath(for: selectedModel) else {
            status = .failed("Модель не установлена")
            return
        }
        
        // Завершаем зависший старый процесс на порту 8795, если приложение было принудительно перезапущено из Xcode
        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-f", "coli.*--port \(port)"]
        try? killer.run()
        killer.waitUntilExit()
        try? await Task.sleep(for: .milliseconds(250))

        status = .starting
        
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: preferredPythonPath())
        proc.currentDirectoryURL = workingDir
        proc.arguments = [
            launcherScript.path,
            "serve",
            "--model", targetModelPath,
            "--port", "\(port)",
            "--topp", "0.85"
        ]
        
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        proc.environment = env
        
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        
        proc.terminationHandler = { [weak self] _ in
            let service = self
            Task { @MainActor in
                service?.process = nil
                if service?.stateIsActive == true {
                    service?.status = .idle
                }
            }
        }
        
        try proc.run()
        self.process = proc
        
        let endpoints = [
            URL(string: "http://" + "127.0.0.1:" + "\(port)/v1/models")!,
            URL(string: "http://" + "127.0.0.1:" + "\(port)/v1/models")!,
            URL(string: "http://" + "127.0.0.1:" + "\(port)/v1/models")!
        ]
        for _ in 0..<90 {
            if !proc.isRunning {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let shortErr = errText.components(separatedBy: .newlines).last ?? "Процесс завершился"
                status = .failed(shortErr.isEmpty ? "Ошибка запуска движка" : shortErr)
                return
            }
            
            for ep in endpoints {
                if let (_, resp) = try? await URLSession.shared.data(from: ep),
                   let code = (resp as? HTTPURLResponse)?.statusCode,
                   (200...404).contains(code) {
                    status = .ready
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        
        stopEngine()
        status = .failed("Таймаут запуска сервера Colibri")
    }
    
    private var stateIsActive: Bool {
        status == .starting || status == .ready || status == .thinking
    }
    
    public func stopEngine() {
        idleTimer?.invalidate()
        idleTimer = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        status = .idle
    }
    
    private func resetIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
            let service = self
            Task { @MainActor in
                service?.stopEngine()
            }
        }
    }
    
    public func ask(systemPrompt: String, userContent: String) async throws -> String {
        try await startEngineIfNeeded()
        status = .thinking
        defer {
            status = .ready
            resetIdleTimer()
        }
        
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 600
        config.timeoutIntervalForResource = 600
        let aiSession = URLSession(configuration: config)
        
        var activeModelName = selectedModel.folderName
        if let modelsURL = URL(string: "http://" + "127.0.0.1:" + "\(port)/v1/models"),
           let (mData, _) = try? await aiSession.data(from: modelsURL),
           let mJson = try? JSONSerialization.jsonObject(with: mData) as? [String: Any],
           let list = mJson["data"] as? [[String: Any]],
           let firstID = list.first?["id"] as? String {
            activeModelName = firstID
        }
        
        let url = URL(string: "http://" + "127.0.0.1:" + "\(port)/v1/chat/completions")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 600
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        // /no_think отключает длинные внутренние рассуждения для быстрого ответа за 3–5 сек
        let physicalRAMGB = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
        let modelWeight = selectedModel.sizeGB
        let ramHeadroom = Double(physicalRAMGB) - modelWeight

        let maxInputChars: Int
        let dynamicMaxTokens: Int
        let depthDirective: String

        if modelWeight <= 4.0 {
            maxInputChars = 1100
            dynamicMaxTokens = 280
            depthDirective = "Provide a clear structured summary (4-6 short bullet points)."
        } else if ramHeadroom >= 14.0 {
            maxInputChars = 1600
            dynamicMaxTokens = 320
            depthDirective = "Provide a clear structured summary."
        } else {
            maxInputChars = 900
            dynamicMaxTokens = 180
            depthDirective = "Answer very briefly in 3-4 one-line bullet points without intro."
        }

        let safeUserContent = String(userContent.prefix(maxInputChars)).replacingOccurrences(of: "\0", with: "")
        let langMap: [String: String] = [
            "ru": "Russian",
            "en": "English",
            "de": "German",
            "es": "Spanish",
            "zh-Hans": "Simplified Chinese"
        ]
        let targetLangName = langMap[L10n.language] ?? "English"
        let fastSystemPrompt = "/no_think Respond strictly in \(targetLangName). " + systemPrompt + " " + depthDirective
        
        let body: [String: Any] = [
            "model": activeModelName,
            "temperature": 0.2,
            "reasoning_effort": "none",
            "max_tokens": dynamicMaxTokens,
            "messages": [
                ["role": "system", "content": fastSystemPrompt],
                ["role": "user", "content": safeUserContent + "\n\n(Language: \(targetLangName))"]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, _) = try await aiSession.data(for: req)
        let rawText = String(data: data, encoding: .utf8) ?? ""
        
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errObj = json["error"] as? [String: Any],
               let errMsg = errObj["message"] as? String {
                if errMsg.contains("failed to process") {
                    stopEngine()
                }
                throw NSError(domain: "MacInfoAI", code: 5, userInfo: [NSLocalizedDescriptionKey: errMsg])
            }
            if let choices = json["choices"] as? [[String: Any]],
               let msg = choices.first?["message"] as? [String: Any] {
                var content = (msg["content"] as? String) ?? (msg["reasoning_content"] as? String) ?? ""
                // Убираем возможные теги <think>...</think>
                if let endThink = content.range(of: "</think>") {
                    content = String(content[endThink.upperBound...])
                }
                let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    lastResponse = cleaned
                    return cleaned
                }
            }
        }
        
        let preview = String(rawText.prefix(200))
        throw NSError(domain: "MacInfoAI", code: 4, userInfo: [NSLocalizedDescriptionKey: "Ответ сервера: \(preview)"])
    }
}
