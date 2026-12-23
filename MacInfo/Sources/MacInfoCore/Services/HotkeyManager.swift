import Foundation
import Combine
import AppKit
import Carbon.HIToolbox

enum HotkeyAction: String, CaseIterable, Identifiable {
    case toggleAudio
    case toggleVideo
    case toggleScreenFull
    case toggleScreenFullCamera
    case toggleScreenSelection
    case toggleScreenWindow
    case screenshotFull
    case screenshotSelection
    case screenshotWindow
    case windowifySelection
    case windowifyWindow
    case openNumlexCalculator
    case liveScreenDraw

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .toggleAudio: return "Запись звука"
        case .toggleVideo: return "Видео с камеры"
        case .toggleScreenFull: return "Запись всего экрана"
        case .toggleScreenFullCamera: return "Весь экран + камера"
        case .toggleScreenSelection: return "Запись выбранной области"
        case .toggleScreenWindow: return "Запись окна"
        case .screenshotFull: return "Снимок всего экрана"
        case .screenshotSelection: return "Снимок области"
        case .screenshotWindow: return "Снимок окна"
        case .windowifySelection: return "Оформить область в рамку"
        case .windowifyWindow: return "Оформить окно в рамку"
        case .openNumlexCalculator: return "Калькулятор Numlex"
        case .liveScreenDraw: return "Рисовать на экране"
        }
    }

    var defaultCombo: KeyCombo? {
        switch self {
        case .toggleAudio:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey | cmdKey))
        case .toggleVideo:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey | cmdKey))
        case .toggleScreenFull:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey | cmdKey))
        case .toggleScreenFullCamera, .toggleScreenSelection, .toggleScreenWindow, .screenshotFull, .screenshotWindow, .windowifySelection, .windowifyWindow, .openNumlexCalculator, .liveScreenDraw:
            return nil
        case .screenshotSelection:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey | cmdKey))
        }
    }
}

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    var displayString: String {
        var out = ""
        if modifiers & UInt32(controlKey) != 0 { out += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { out += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { out += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { out += "⌘" }
        out += Self.keyName(for: keyCode)
        return out
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }

    static func keyName(for code: UInt32) -> String {
        let map: [UInt32: String] = [
            UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
            UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
            UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
            UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
            UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
            UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
            UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
            UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
            UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
            UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
            UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
            UInt32(kVK_ANSI_9): "9", UInt32(kVK_Space): "Space",
            UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥", UInt32(kVK_Delete): "⌫",
            UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
            UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
            UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3",
            UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
            UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
            UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
            UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15",
            UInt32(kVK_F16): "F16", UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18",
            UInt32(kVK_F19): "F19", UInt32(kVK_F20): "F20"
        ]
        return map[code] ?? "#\(code)"
    }
}

@MainActor
final class HotkeyManager: ObservableObject {
    static let shared = HotkeyManager()

    @Published private(set) var combos: [HotkeyAction: KeyCombo] = [:]
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var handlerInstalled = false

    private init() { load() }

    func start() {
        installHandlerIfNeeded()
        reregisterAll()
    }

    func combo(for action: HotkeyAction) -> KeyCombo? { combos[action] }

    func setCombo(_ combo: KeyCombo?, for action: HotkeyAction) {
        if let combo { combos[action] = combo } else { combos.removeValue(forKey: action) }
        save()
        reregisterAll()
    }

    func resetDefaults() {
        var next: [HotkeyAction: KeyCombo] = [:]
        for action in HotkeyAction.allCases {
            if let def = action.defaultCombo { next[action] = def }
        }
        combos = next
        save()
        reregisterAll()
    }

    private func load() {
        let key = "macinfo_hotkeys_v1"
        guard let data = UserDefaults.standard.data(forKey: key),
              let raw = try? JSONDecoder().decode([String: KeyCombo].self, from: data) else {
            resetDefaults()
            return
        }
        var loaded: [HotkeyAction: KeyCombo] = [:]
        for action in HotkeyAction.allCases {
            if let c = raw[action.rawValue] { loaded[action] = c }
        }
        combos = loaded
    }

    private func save() {
        var raw: [String: KeyCombo] = [:]
        for (k, v) in combos { raw[k.rawValue] = v }
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: "macinfo_hotkeys_v1")
        }
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hkID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            let id = hkID.id
            Task { @MainActor in HotkeyManager.shared.handleHotKey(id: id) }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = true
    }

    private func reregisterAll() {
        for (_, ref) in hotKeyRefs { UnregisterEventHotKey(ref) }
        hotKeyRefs.removeAll()
        let signature: OSType = 0x4D49484B
        for (idx, action) in HotkeyAction.allCases.enumerated() {
            guard let c = combos[action], c.modifiers != 0 else { continue }
            let id = UInt32(idx + 1)
            let hkID = EventHotKeyID(signature: signature, id: id)
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(c.keyCode, c.modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                hotKeyRefs[id] = ref
            }
        }
    }

    private func handleHotKey(id: UInt32) {
        let index = Int(id) - 1
        guard HotkeyAction.allCases.indices.contains(index) else { return }
        let action = HotkeyAction.allCases[index]
        let audioMgr = AudioDeviceManager.shared
        let raw = UserDefaults.standard.string(forKey: "macinfo_window_audio_opt") ?? ScreenAudioOption.systemOnly.rawValue
        let opt = ScreenAudioOption(rawValue: raw) ?? .systemOnly

        switch action {
        case .toggleAudio: audioMgr.toggleRecording()
        case .toggleVideo: audioMgr.toggleVideoRecording()
        case .toggleScreenFull: audioMgr.startScreenRecording(mode: .fullScreen, audio: opt)
        case .toggleScreenFullCamera: audioMgr.startScreenRecording(mode: .fullScreenCamera, audio: opt)
        case .toggleScreenSelection: audioMgr.startScreenRecording(mode: .selection, audio: opt)
        case .toggleScreenWindow: audioMgr.startScreenRecording(mode: .window, audio: opt)
        case .screenshotFull: audioMgr.takeScreenshot(mode: .fullScreen)
        case .screenshotSelection: audioMgr.takeScreenshot(mode: .selection)
        case .screenshotWindow: audioMgr.takeScreenshot(mode: .window)
        case .windowifySelection: WindowifyWindowController.shared.captureSelectionImmediately()
        case .windowifyWindow: WindowifyWindowController.shared.captureWindowImmediately()
        case .openNumlexCalculator: NumlexCalculatorWindowController.shared.show()
        case .liveScreenDraw: ScreenDrawOverlayController.shared.toggle()
        }
    }
}
