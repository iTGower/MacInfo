import Combine
import Foundation
import IOKit

struct BluetoothDeviceBattery: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let percentage: Int
    let details: String?
}

@MainActor
final class BluetoothBatteryMonitor: ObservableObject {
    static let shared = BluetoothBatteryMonitor()

    @Published private(set) var devices: [BluetoothDeviceBattery] = []
    private var timer: Timer?
    private var isActive = false

    var lowestPercentage: Int? {
        devices.map(\.percentage).min()
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            refresh()
            timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func refresh() {
        Task {
            let result = await Task.detached(priority: .utility) {
                Self.collectBatteries()
            }.value
            self.devices = result
        }
    }

    nonisolated private static func collectBatteries() -> [BluetoothDeviceBattery] {
        var found: [String: BluetoothDeviceBattery] = [:]

        // 1. IOKit AppleDeviceManagementHIDEventService (Magic Mouse, Keyboard, Trackpad, AirPods, Gamepads)
        var iterator: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            var service = IOIteratorNext(iterator)
            while service != 0 {
                defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let props = propsRef?.takeRetainedValue() as? [String: Any] else { continue }

                let name = (props["Product"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !name.isEmpty else { continue }
                let addr = ((props["DeviceAddress"] as? String) ?? name).lowercased()

                let mainPct = props["BatteryPercent"] as? Int
                let left = props["BatteryPercentLeft"] as? Int
                let right = props["BatteryPercentRight"] as? Int
                let casePct = props["BatteryPercentCase"] as? Int

                var parts: [String] = []
                if let l = left, l >= 0 { parts.append("L \(l)%") }
                if let r = right, r >= 0 { parts.append("R \(r)%") }
                if let c = casePct, c >= 0 { parts.append("Case \(c)%") }

                let candidates = [mainPct, left, right].compactMap { $0 }.filter { $0 >= 0 && $0 <= 100 }
                guard let pct = candidates.min() else { continue }

                found[addr] = BluetoothDeviceBattery(
                    id: addr,
                    name: name,
                    percentage: pct,
                    details: parts.isEmpty ? nil : parts.joined(separator: " · ")
                )
            }
        }

        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
