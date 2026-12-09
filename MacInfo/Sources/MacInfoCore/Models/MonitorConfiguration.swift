import Foundation

public enum MonitorPanel: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, gpu, storage, network, sensors, power
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cpu: return L("Процессор")
        case .memory: return L("Память")
        case .gpu: return L("Графика")
        case .storage: return L("Накопители")
        case .network: return L("Сеть")
        case .sensors: return L("Охлаждение")
        case .power: return L("Питание")
        }
    }

    public static func from(menuMetric: String) -> MonitorPanel? {
        switch menuMetric {
        case "cpu": return .cpu
        case "memory": return .memory
        case "gpu", "fps": return .gpu
        case "storage": return .storage
        case "battery": return .power
        case "temperature", "fans": return .sensors
        case "network": return .network
        default: return nil
        }
    }
}

public enum MenuBarMetric: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, gpu, storage, battery, temperature, fans, fps, network
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "RAM"
        case .gpu: return "GPU"
        case .storage: return L("Накопитель")
        case .battery: return L("Батарея")
        case .temperature: return L("Температура CPU")
        case .fans: return L("Обороты вентиляторов")
        case .fps: return "FPS"
        case .network: return L("Загрузка сети")
        }
    }

    public var width: CGFloat {
        switch self {
        case .network: return 58
        case .fans: return 38
        case .temperature: return 28
        default: return 32
        }
    }
}

public struct MenuBarConfiguration: Equatable, Sendable {
    public var metrics: [MenuBarMetric]
    public static let defaultEncoded = #"["cpu"]"#

    public init(encoded: String) {
        guard let data = encoded.data(using: .utf8),
              let values = try? JSONDecoder().decode([String].self, from: data) else {
            metrics = [.cpu]
            return
        }
        var seen: Set<String> = []
        metrics = values.compactMap { value in
            guard seen.insert(value).inserted else { return nil }
            return MenuBarMetric(rawValue: value)
        }
    }

    public var encoded: String {
        String(decoding: (try? JSONEncoder().encode(metrics.map(\.rawValue))) ?? Data(), as: UTF8.self)
    }

    public mutating func set(_ metric: MenuBarMetric, enabled: Bool) {
        if enabled && !metrics.contains(metric) { metrics.append(metric) }
        if !enabled { metrics.removeAll { $0 == metric } }
    }

    public mutating func move(_ metric: MenuBarMetric, offset: Int) {
        guard let index = metrics.firstIndex(of: metric), metrics.indices.contains(index + offset) else { return }
        metrics.swapAt(index, index + offset)
    }
}

public struct MonitorConfiguration: Equatable, Sendable {
    public var panels: [MonitorPanel]
    public static let defaultEncoded = #"["cpu","memory","gpu","storage","network","sensors","power"]"#

    public init(encoded: String) {
        guard let data = encoded.data(using: .utf8), let values = try? JSONDecoder().decode([String].self, from: data) else {
            panels = MonitorPanel.allCases; return
        }
        var seen: Set<String> = []
        panels = values.compactMap { value in guard seen.insert(value).inserted else { return nil }; return MonitorPanel(rawValue: value) }
    }

    public var encoded: String { String(decoding: (try? JSONEncoder().encode(panels.map(\.rawValue))) ?? Data(), as: UTF8.self) }

    public func ordered(prioritizing menuMetricsEncoded: String) -> [MonitorPanel] {
        var result = panels
        let activeMetrics = MenuBarConfiguration(encoded: menuMetricsEncoded).metrics
        for metric in activeMetrics.reversed() {
            if let target = MonitorPanel.from(menuMetric: metric.rawValue),
               let index = result.firstIndex(of: target) {
                let panel = result.remove(at: index)
                result.insert(panel, at: 0)
            }
        }
        return result
    }

    public mutating func set(_ panel: MonitorPanel, enabled: Bool) {
        if enabled && !panels.contains(panel) { panels.append(panel) }
        if !enabled { panels.removeAll { $0 == panel } }
    }

    public mutating func move(_ panel: MonitorPanel, offset: Int) {
        guard let index = panels.firstIndex(of: panel), panels.indices.contains(index + offset) else { return }
        panels.swapAt(index, index + offset)
    }
}


