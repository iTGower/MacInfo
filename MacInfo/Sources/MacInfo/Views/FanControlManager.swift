//
//  FanControlManager.swift
//  MacInfo
//
//  Created by iTGemini on 28.11.2026.
//

import Foundation
import SwiftUI
import ServiceManagement
import Combine

@objc(FanHelperProtocol)
protocol FanHelperProtocol {
    func setFanSpeed(fanIndex: Int, targetRpm: Int, isManual: Bool, withReply reply: @escaping (Bool) -> Void)
    func getVersion(withReply reply: @escaping (String) -> Void)
}

enum FanControlMode: String, CaseIterable, Identifiable {
    case auto
    case constant
    case curve
    
    var id: String { rawValue }
    
    var localizedName: String {
        switch self {
        case .auto: return L("Авто")
        case .constant: return L("Вручную")
        case .curve: return L("Кривая")
        }
    }
}

enum FanCurvePreset: String, CaseIterable, Identifiable {
    case silent
    case balanced
    case gaming
    
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .silent: return L("Тихий")
        case .balanced: return L("Баланс")
        case .gaming: return L("Игры")
        }
    }
    
    var icon: String {
        switch self {
        case .silent: return "leaf"
        case .balanced: return "gauge.with.dots.needle.33percent"
        case .gaming: return "flame"
        }
    }
    
    var points: [FanCurvePoint] {
        switch self {
        case .silent:
            return [
                FanCurvePoint(temp: 55, speed: 0),
                FanCurvePoint(temp: 70, speed: 25),
                FanCurvePoint(temp: 85, speed: 60),
                FanCurvePoint(temp: 95, speed: 95)
            ]
        case .balanced:
            return [
                FanCurvePoint(temp: 45, speed: 0),
                FanCurvePoint(temp: 65, speed: 30),
                FanCurvePoint(temp: 80, speed: 65),
                FanCurvePoint(temp: 95, speed: 100)
            ]
        case .gaming:
            return [
                FanCurvePoint(temp: 40, speed: 45),
                FanCurvePoint(temp: 55, speed: 70),
                FanCurvePoint(temp: 70, speed: 90),
                FanCurvePoint(temp: 85, speed: 100)
            ]
        }
    }
}

struct FanCurvePoint: Identifiable, Codable {
    var id = UUID()
    var temp: Double    // °C (30...100)
    var speed: Double   // % (0...100)
}

@MainActor
final class FanControlStore: ObservableObject {
    static let shared = FanControlStore()
    
    private let helperIdentifier = "com.opusiT.MacInfo.FanHelper"
    
    @Published var controlMode: FanControlMode = .auto {
        didSet { saveSettings() }
    }
    @Published var constantPercent: Double = 50.0 {
        didSet { saveSettings() }
    }
    @Published var curvePoints: [FanCurvePoint] = [
        FanCurvePoint(temp: 45, speed: 0),
        FanCurvePoint(temp: 65, speed: 30),
        FanCurvePoint(temp: 80, speed: 65),
        FanCurvePoint(temp: 95, speed: 100)
    ] {
        didSet { saveSettings() }
    }
    @Published var helperStatusError: String? = nil
    @Published var activePreset: FanCurvePreset? = nil
    
    private var xpcConnection: NSXPCConnection?
    private let lock = NSLock()
    private var lastAppliedRpm: [Int: Int] = [:]
    private var isLoadingSettings = false
    
    private enum DefaultsKeys {
        static let mode = "macinfo_fan_control_mode"
        static let constant = "macinfo_fan_constant_percent"
        static let curve = "macinfo_fan_curve_points"
    }
    
    private init() {
        loadSettings()
    }
    
    // MARK: - Применение режимов по данным MonitorStore
    
    func applyPreset(_ preset: FanCurvePreset, fans: [FanReading], maxTemp: Double) {
        objectWillChange.send()
        activePreset = preset
        controlMode = .curve
        curvePoints = preset.points.map { FanCurvePoint(temp: $0.temp, speed: $0.speed) }
        lastAppliedRpm.removeAll()
        sync(fans: fans, maxTemp: maxTemp, forceAutoReset: true)
    }
    
    @Published var manualFanTargets: [Int: Int] = [:]

    func setManualTarget(fanIndex: Int, rpm: Int) {
        _ = ensureHelperRegistered()
        manualFanTargets[fanIndex] = rpm
        sendSpeedToHelper(fanIndex: fanIndex, targetRpm: rpm, isManual: true)
    }

    func setManualTargets(_ targets: [Int: Int]) {
        _ = ensureHelperRegistered()
        manualFanTargets = targets
        for (idx, rpm) in targets.sorted(by: { $0.key < $1.key }) {
            sendSpeedToHelper(fanIndex: idx, targetRpm: rpm, isManual: true)
        }
    }

    func clearManualTargets(fanCount: Int) {
        manualFanTargets.removeAll()
        controlMode = .auto
        resetAllFansToAuto(fanCount: max(1, fanCount))
    }

    func sync(fans: [FanReading], maxTemp: Double, forceAutoReset: Bool = false) {
        guard !fans.isEmpty else { return }
        if !manualFanTargets.isEmpty && !forceAutoReset {
            for (smcIndex, _) in fans.enumerated() {
                if let target = manualFanTargets[smcIndex] {
                    sendSpeedToHelper(fanIndex: smcIndex, targetRpm: target, isManual: true)
                }
            }
            return
        }
        if controlMode == .auto && !forceAutoReset {
            return
        }
        
        for (smcIndex, fan) in fans.enumerated() {
            let currentRpm = Int(fan.current)
            let rawMax = Int(fan.maximum ?? 0)
            
            // Пропускаем неактивные разъёмы (например, F0 или F2 на материнских платах),
            // но сохраняем реальный smcIndex для активных вентиляторов (F1, F3, F4)
            if currentRpm <= 0 && rawMax <= 0 {
                continue
            }
            
            let minRpm = Int(fan.minimum ?? 0)
            let maxRpm = (rawMax <= currentRpm || rawMax < 1500) ? max(Int(Double(currentRpm) * 1.5), 2500) : rawMax
            
            switch controlMode {
            case .auto:
                lastAppliedRpm.removeAll()
                sendSpeedToHelper(fanIndex: smcIndex, targetRpm: 0, isManual: false)
                
            case .constant:
                let targetRpm = calculateRpm(percent: constantPercent, min: minRpm, max: maxRpm)
                lastAppliedRpm[smcIndex] = targetRpm
                sendSpeedToHelper(fanIndex: smcIndex, targetRpm: targetRpm, isManual: true)
                
            case .curve:
                let percent = interpolateSpeed(for: maxTemp)
                if percent <= 0 {
                    if lastAppliedRpm[smcIndex] != 0 {
                        lastAppliedRpm[smcIndex] = 0
                        sendSpeedToHelper(fanIndex: smcIndex, targetRpm: 0, isManual: false)
                    }
                } else {
                    let rawTargetRpm = calculateRpm(percent: percent, min: minRpm, max: maxRpm)
                    let previousRpm = lastAppliedRpm[smcIndex] ?? rawTargetRpm
                    let finalTargetRpm = abs(rawTargetRpm - previousRpm) >= 80 ? rawTargetRpm : previousRpm
                    lastAppliedRpm[smcIndex] = finalTargetRpm
                    sendSpeedToHelper(fanIndex: smcIndex, targetRpm: finalTargetRpm, isManual: true)
                }
            }
        }
    }
    
    func resetAllFansToAuto(fanCount: Int) {
        for index in 0..<fanCount {
            sendSpeedToHelper(fanIndex: index, targetRpm: 0, isManual: false)
        }
    }
    
    // MARK: - XPC & SMAppService
    
    @discardableResult
    func ensureHelperRegistered() -> Bool {
        let service = SMAppService.daemon(plistName: "\(helperIdentifier).plist")
        
        switch service.status {
        case .enabled:
            helperStatusError = nil
            return true
        case .notRegistered, .notFound:
            do {
                try service.register()
                let ok = service.status == .enabled
                helperStatusError = ok ? nil : L("Требуется разрешение в Системных настройках")
                if !ok {
                    SMAppService.openSystemSettingsLoginItems()
                }
                return ok
            } catch {
                helperStatusError = error.localizedDescription
                return false
            }
        case .requiresApproval:
            helperStatusError = L("Разрешите фоновую службу MacInfo в Настройках macOS")
            SMAppService.openSystemSettingsLoginItems()
            return false
        @unknown default:
            return false
        }
    }
    
    private func getConnection() -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        
        if let existing = xpcConnection {
            return existing
        }
        
        let connection = NSXPCConnection(machServiceName: helperIdentifier, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
        
        connection.invalidationHandler = { [weak self] in
            self?.lock.lock()
            self?.xpcConnection = nil
            self?.lock.unlock()
        }
        
        connection.resume()
        xpcConnection = connection
        return connection
    }
    
    private func sendSpeedToHelper(fanIndex: Int, targetRpm: Int, isManual: Bool) {
        guard ensureHelperRegistered() else { return }
        
        let connection = getConnection()
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            self?.lock.lock()
            self?.xpcConnection = nil
            self?.lock.unlock()
            Task { @MainActor in
                self?.helperStatusError = error.localizedDescription
            }
        } as? FanHelperProtocol
        
        proxy?.setFanSpeed(fanIndex: fanIndex, targetRpm: targetRpm, isManual: isManual) { success in
            if !success {
                Task { @MainActor in
                    self.helperStatusError = L("SMC отклонил запись оборотов")
                }
            }
        }
    }
    
    // MARK: - Расчёты и сохранение
    
    private func calculateRpm(percent: Double, min: Int, max: Int) -> Int {
        let clamped = Swift.max(0, Swift.min(100, percent))
        return Int(Double(min) + Double(max - min) * (clamped / 100.0))
    }
    
    private func interpolateSpeed(for temp: Double) -> Double {
        let sorted = curvePoints.sorted { $0.temp < $1.temp }
        guard let first = sorted.first, let last = sorted.last else { return 0 }
        if temp <= first.temp { return first.speed }
        if temp >= last.temp { return last.speed }
        
        for i in 0..<(sorted.count - 1) {
            let p1 = sorted[i]
            let p2 = sorted[i + 1]
            if temp >= p1.temp && temp <= p2.temp {
                let ratio = (temp - p1.temp) / (p2.temp - p1.temp)
                let curveRatio = pow(ratio, 2.0)
                return p1.speed + curveRatio * (p2.speed - p1.speed)
            }
        }
        return 0
    }
    
    private func saveSettings() {
        guard !isLoadingSettings else { return }
        let defaults = UserDefaults.standard
        defaults.set(controlMode.rawValue, forKey: DefaultsKeys.mode)
        defaults.set(constantPercent, forKey: DefaultsKeys.constant)
        if let encoded = try? JSONEncoder().encode(curvePoints) {
            defaults.set(encoded, forKey: DefaultsKeys.curve)
        }
    }
    private func loadSettings() {
        isLoadingSettings = true
        defer { isLoadingSettings = false }
        let defaults = UserDefaults.standard
        if let modeRaw = defaults.string(forKey: DefaultsKeys.mode),
           let savedMode = FanControlMode(rawValue: modeRaw) {
            self.controlMode = savedMode
        }
        if defaults.object(forKey: DefaultsKeys.constant) != nil {
            self.constantPercent = defaults.double(forKey: DefaultsKeys.constant)
        }
        if let data = defaults.data(forKey: DefaultsKeys.curve),
           let decoded = try? JSONDecoder().decode([FanCurvePoint].self, from: data),
           !decoded.isEmpty {
            self.curvePoints = decoded
        }
    }
}
