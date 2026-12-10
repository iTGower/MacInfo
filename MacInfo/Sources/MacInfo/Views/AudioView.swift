import AppKit
import CoreAudio
import SwiftUI

struct AudioView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @StateObject private var deviceManager = AudioDeviceManager()
    @State private var selectedTab: Int = 0
    @State private var audioInfo = AudioInfo(codecName: "", vendorName: "", deviceName: "", layoutId: "", driver: "", codecHex: "", vendorHex: "", deviceHex: "")
    @State private var copiedField: String?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(
                eyebrow: L("Оборудование / Звук"),
                title: L("Аудио"),
                description: L("Активные устройства вывода и ввода, громкость и параметры аудиоконтроллера.")
            )
            
            MetricCard(title: activeDeviceDisplayName, icon: fetchAudioSystemIcon(), tint: Palette.cyan) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Picker("", selection: $selectedTab) {
                            Text(L("Вывод")).tag(0)
                            Text(L("Ввод")).tag(1)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 220)
                        
                        Spacer()
                        
                        deviceMenu
                    }
                    
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(selectedTab == 0 ? L("Громкость вывода") : L("Громкость ввода"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            let vol = selectedTab == 0 ? deviceManager.outputVolume : deviceManager.inputVolume
                            Text("\(Int((vol * 100).rounded()))%")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        
                        HStack(spacing: 10) {
                            Image(systemName: selectedTab == 0 ? "speaker.fill" : "mic.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            
                            Slider(
                                value: selectedTab == 0 ? $deviceManager.outputVolume : $deviceManager.inputVolume,
                                in: 0...1
                            )
                            .tint(Palette.cyan)
                            
                            Image(systemName: selectedTab == 0 ? "speaker.wave.3.fill" : "mic.and.signal.meter.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    
                    Divider().opacity(0.3)
                    
                    specsRows
                }
            }
            
            HStack(spacing: 12) {
                Button(L("Настройки звука"), systemImage: "speaker.wave.2") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button(L("Настройка Audio-MIDI"), systemImage: "slider.horizontal.3") {
                    let appURL = URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app")
                    NSWorkspace.shared.open(appURL)
                }
            }
        }
        .onAppear {
            deviceManager.updateDevices()
            deviceManager.updateActiveDeviceFromSystem()
            refreshSystemAudioInfo()
        }
        .onChange(of: deviceManager.selectedOutputDeviceID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                refreshSystemAudioInfo()
            }
        }
        .onChange(of: deviceManager.selectedInputDeviceID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                refreshSystemAudioInfo()
            }
        }
    }
    
    private var currentDevices: [AudioDevice] {
        selectedTab == 0 ? deviceManager.outputDevices : deviceManager.inputDevices
    }
    
    private var currentSelectedID: AudioObjectID {
        selectedTab == 0 ? deviceManager.selectedOutputDeviceID : deviceManager.selectedInputDeviceID
    }
    
    private var activeDevice: AudioDevice? {
        currentDevices.first(where: { $0.id == currentSelectedID })
    }
    
    private var activeDeviceDisplayName: String {
        guard let dev = activeDevice else { return L("Нет устройств") }
        return localizeDeviceName(dev.name)
    }
    
    @ViewBuilder
    private var deviceMenu: some View {
        Menu {
            if currentDevices.isEmpty {
                Text(L("Нет устройств"))
            } else {
                ForEach(currentDevices) { device in
                    Button {
                        if selectedTab == 0 {
                            deviceManager.selectedOutputDeviceID = device.id
                        } else {
                            deviceManager.selectedInputDeviceID = device.id
                        }
                    } label: {
                        HStack {
                            Text(localizeDeviceName(device.name))
                            if device.id == currentSelectedID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(activeDeviceDisplayName)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
    
    @ViewBuilder
    private var specsRows: some View {
        let hasHCAudioData = selectedTab == 0 && (
            !audioInfo.vendorName.isEmpty ||
            !audioInfo.codecName.isEmpty ||
            !audioInfo.layoutId.isEmpty ||
            !audioInfo.deviceName.isEmpty
        )
        let driverUpper = audioInfo.driver.uppercased()
        let isBluetooth = driverUpper.contains("BLUETOOTH")
        let isBuiltInMac = driverUpper == "BUILT-IN" || driverUpper == "VIRTUAL" || driverUpper == "AIRPLAY"
        let isWirelessOrDigital = ["USB", "HDMI", "DISPLAYPORT"].contains(driverUpper) || isBluetooth || isBuiltInMac
        
        if let dev = activeDevice {
            if hasHCAudioData {
                if !audioInfo.driver.isEmpty {
                    copyableRow(title: isWirelessOrDigital ? L("Транспорт") : L("Driver"), value: audioInfo.driver)
                }
                if !audioInfo.codecName.isEmpty {
                    let suffix = audioInfo.codecHex.isEmpty ? "" : " (\(audioInfo.codecHex))"
                    copyableRow(title: isWirelessOrDigital ? L("Продукт") : L("Кодек"), value: localizeDeviceName(audioInfo.codecName) + suffix)
                }
                if !audioInfo.vendorName.isEmpty && !isBluetooth {
                    let title = (driverUpper == "HDMI" || driverUpper == "DISPLAYPORT") ? L("Видеокарта") : L("Manufacturer")
                    let suffix = audioInfo.vendorHex.isEmpty ? "" : " (\(audioInfo.vendorHex))"
                    copyableRow(title: title, value: audioInfo.vendorName + suffix)
                }
                if !audioInfo.deviceName.isEmpty && !isBuiltInMac {
                    let suffix = audioInfo.deviceHex.isEmpty ? "" : " (\(audioInfo.deviceHex))"
                    copyableRow(title: isBluetooth ? L("Интерфейс") : L("Device ID"), value: audioInfo.deviceName + suffix)
                }
                if !audioInfo.layoutId.isEmpty && !isBluetooth {
                    copyableRow(title: "Layout ID", value: audioInfo.layoutId)
                }
            } else {
                copyableRow(title: L("Транспорт"), value: localizeTransport(dev.transportType))
                copyableRow(title: L("Устройство"), value: localizeDeviceName(dev.name))
            }
        } else {
            DetailRow(title: L("Устройство"), value: L("Нет устройств"))
        }
    }
    
    @ViewBuilder
    private func copyableRow(title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if copiedField == title {
                Text(L("Скопировано"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
            }
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .textSelection(.enabled)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copiedField = title
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if copiedField == title { copiedField = nil }
            }
        }
    }
    
    private func refreshSystemAudioInfo() {
        Task {
            let info = await Task.detached(priority: .userInitiated) {
                HCAudio.shared.getAudioInfo()
            }.value
            self.audioInfo = info
        }
    }
    private func localizeTransport(_ raw: String) -> String {
        switch raw {
        case "Встроенный": return L("Встроенный")
        default: return raw
        }
    }
    
    private func localizeDeviceName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower == "airplay", !audioInfo.codecName.isEmpty, audioInfo.codecName.lowercased() != "airplay" {
            return audioInfo.codecName
        }
        if lower.contains("внешние наушники") || lower.contains("external headphones") || lower == "headphones" {
            return L("Внешние наушники")
        }
        if lower.contains("mac mini") && (lower.contains("динамики") || lower.contains("speakers")) {
            return L("Динамики Mac mini")
        }
        if lower.contains("встроенные динамики") || lower.contains("built-in speakers") {
            return L("Встроенные динамики")
        }
        if lower.contains("встроенный микрофон") || lower.contains("built-in microphone") {
            return L("Встроенный микрофон")
        }
        return name
    }
    private func fetchAudioSystemIcon() -> String {
        guard let dev = activeDevice else {
            return selectedTab == 0 ? "speaker.wave.2.fill" : "mic.fill"
        }
        if selectedTab == 1 {
            let lower = dev.name.lowercased()
            return (lower.contains("наушники") || lower.contains("headph") || lower.contains("airpods")) ? "headphones" : "mic.fill"
        }
        let all = "\(audioInfo.driver) \(audioInfo.codecName) \(dev.name)".uppercased()
        if all.contains("AIRPLAY") { return "airplayaudio" }
        if all.contains("НАУШНИКИ") || all.contains("HEADPH") || all.contains("AIRPODS") { return "headphones" }
        if all.contains("MAC MINI") || all.contains("ДИНАМИКИ") || all.contains("BUILT-IN") || all.contains("APPLEALC") || all.contains("REALTEK") {
            let model = monitor.hardware.model.lowercased()
            if model.contains("imac") { return "desktopcomputer" }
            if model.contains("macbook") { return "laptopcomputer" }
            return "macmini.fill"
        }
        if all.contains("BLUETOOTH") || all.contains("JBL") || all.contains("SONY") || all.contains("EDIFIER") { return "hifispeaker.fill" }
        if all.contains("TV") || all.contains("WEBOS") || all.contains("HDMI") { return "tv" }
        if all.contains("DISPLAY") || all.contains("MONITOR") || all.contains("DISPLAYPORT") { return "display" }
        return "speaker.wave.2.fill"
    }
}
