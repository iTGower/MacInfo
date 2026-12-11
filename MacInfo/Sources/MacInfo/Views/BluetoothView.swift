//
//  BluetoothView.swift
//  MacInfo
//
//  Created by iTGemini on 10.12.2026.
//

import SwiftUI

struct BluetoothView: View {
    @StateObject private var viewModel = BluetoothViewModel()
    @State private var expandedDeviceId: String? = nil
    @State private var hoveredDeviceId: String? = nil
    @State private var isControllerAddressHidden = true
    
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                controllerCard
                
                if !viewModel.hasHardware {
                    noHardwareCard
                } else if viewModel.devices.isEmpty {
                    emptyStateCard
                } else {
                    ForEach(viewModel.devices) { device in
                        deviceRow(device)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .onAppear {
            viewModel.refresh()
        }
    }
    
    private var controllerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let btImage = NSImage(named: NSImage.bluetoothTemplateName) {
                    Image(nsImage: btImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 16, height: 16)
                        .foregroundColor(viewModel.isPoweredOn ? .accentColor : .secondary)
                }
                
                Text("Bluetooth")
                    .font(.system(size: 14, weight: .bold))
                
                Spacer()

                if viewModel.hasHardware {
                    Toggle("", isOn: Binding(
                        get: { viewModel.isPoweredOn },
                        set: { viewModel.setPower($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
                
                if viewModel.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                } else {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.refresh()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            
            Divider().opacity(0.3)
            
            HStack {
                Text(L("Статус"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusIndicatorColor)
                        .frame(width: 8, height: 8)
                    Text(statusText)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            
            HStack {
                Text(L("MAC-адрес контроллера"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
                
                if viewModel.controllerAddress == "—" {
                    Text("—")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(.primary.opacity(0.85))
                } else {
                    HStack(spacing: 6) {
                        if isControllerAddressHidden {
                            Text(String(repeating: "•", count: 11))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.primary.opacity(0.85))
                        } else {
                            Text(viewModel.controllerAddress)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundColor(.primary.opacity(0.85))
                                .textSelection(.enabled)
                        }
                        
                        Button {
                            isControllerAddressHidden.toggle()
                        } label: {
                            Image(systemName: isControllerAddressHidden ? "eye.slash" : "eye")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            if let chipset = viewModel.controllerInfo.chipset, !chipset.isEmpty {
                controllerDetailRow(label: L("Чипсет"), value: chipset)
            }
            
            if let transport = viewModel.controllerInfo.transport, !transport.isEmpty {
                controllerDetailRow(label: L("Транспорт"), value: transport)
            }
            
            if let usbPort = viewModel.controllerInfo.usbPortPath, !usbPort.isEmpty {
                HStack(spacing: 6) {
                    Text(L("USB-порт"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                    
                    if let connector = viewModel.controllerInfo.usbConnectorType {
                        let isInternal = (connector == 255)
                        let statusTitle = isInternal ? L("Внутренний") : L("Внешний")
                        
                        Text("\(statusTitle) (\(connector))")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(isInternal ? .green : .orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill((isInternal ? Color.green : Color.orange).opacity(0.15))
                            )
                    }
                    
                    Text(usbPort)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(.primary.opacity(0.85))
                        .textSelection(.enabled)
                }
            }
            
            if let btVersion = viewModel.controllerInfo.bluetoothVersion, !btVersion.isEmpty {
                controllerDetailRow(label: L("Версия Bluetooth"), value: btVersion)
            }
            
            if let firmware = viewModel.controllerInfo.firmwareVersion, !firmware.isEmpty {
                controllerDetailRow(label: L("Прошивка"), value: firmware)
            }
            
            if let ids = viewModel.controllerInfo.vendorProductIDs, !ids.isEmpty {
                controllerDetailRow(label: L("ID устройства"), value: ids, monospaced: true)
            }

            Divider().opacity(0.3)

            HStack(spacing: 10) {
                Button {
                    viewModel.restartBluetoothDaemon()
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isRestartingDaemon {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(L("Перезапустить службу"))
                    }
                }
                .controlSize(.small)
                .disabled(viewModel.isRestartingDaemon)

                Button(L("Настройки Bluetooth"), systemImage: "gear") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
    
    private var statusIndicatorColor: Color {
        if !viewModel.hasHardware {
            return Color.orange.opacity(0.75)
        }
        return viewModel.isPoweredOn ? Color.green : Color.gray.opacity(0.6)
    }
    
    private var statusText: String {
        if !viewModel.hasHardware {
            return L("Не обнаружен")
        }
        return viewModel.isPoweredOn ? L("Включён") : L("Выключен")
    }
    
    private func controllerDetailRow(label: String, value: String, monospaced: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium, design: monospaced ? .monospaced : .default))
                .foregroundColor(.primary.opacity(0.85))
                .textSelection(.enabled)
        }
    }
    
    private var noHardwareCard: some View {
        VStack(spacing: 6) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 20))
                .foregroundColor(.secondary)
            Text(L("Модуль Bluetooth не обнаружен"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.primary.opacity(0.85))
            Text(L("Адаптер отсутствует или отключён в настройках BIOS"))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
    
    private var emptyStateCard: some View {
        HStack {
            Spacer()
            Text(L("Нет сопряжённых устройств"))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
    
    private func deviceRow(_ item: BluetoothDeviceItem) -> some View {
        let isExpanded = expandedDeviceId == item.id
        let isHovered = hoveredDeviceId == item.id
        
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedDeviceId = isExpanded ? nil : item.id
                }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: item.systemIconName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(item.isConnected ? .accentColor : .primary.opacity(0.45))
                        .frame(width: 24, height: 24, alignment: .center)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.primary)
                        
                        HStack(spacing: 4) {
                            Circle()
                                .fill(item.isConnected ? Color.green : Color.gray.opacity(0.6))
                                .frame(width: 8, height: 8)
                            Text(item.isConnected ? L("Подключено") : L("Не подключено"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    if let battery = item.batteryLevel, item.isConnected {
                        HStack(spacing: 4) {
                            Image(systemName: batteryIcon(for: battery))
                                .font(.system(size: 11))
                                .foregroundColor(battery <= 20 ? .red : .green)
                            Text("\(battery)%")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                        .padding(.trailing, 4)
                    }

                    if viewModel.isPoweredOn && item.address != "—" {
                        Button {
                            viewModel.toggleConnection(for: item)
                        } label: {
                            if viewModel.busyDeviceIDs.contains(item.address) {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text(item.isConnected ? L("Отключить") : L("Подключить"))
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                        .controlSize(.small)
                        .disabled(viewModel.busyDeviceIDs.contains(item.address))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.primary.opacity(0.25))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            if isExpanded {
                Divider()
                    .opacity(0.3)
                    .padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 6) {
                    BluetoothHiddenMACRow(
                        label: L("MAC-адрес:"),
                        value: item.address
                    )
                    infoRow(label: L("Тип устройства:"), value: item.deviceType)
                    if let battery = item.batteryLevel {
                        infoRow(label: L("Заряд батареи:"), value: "\(battery)%")
                    }
                    if let rssi = item.rssi {
                        infoRow(label: L("Сигнал (RSSI):"), value: "\(rssi) dBm")
                    }
                    if let firmware = item.firmwareVersion, !firmware.isEmpty {
                        infoRow(label: L("Прошивка:"), value: firmware)
                    }
                    if let ids = item.vendorProductIDs, !ids.isEmpty {
                        infoRow(label: L("ID устройства:"), value: ids)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.01))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(isHovered ? 0.8 : 0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(isHovered ? 0.12 : 0.06), lineWidth: 1)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                hoveredDeviceId = hovering ? item.id : nil
            }
        }
    }
    
    private func infoRow(label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.primary.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: 130, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .foregroundColor(.primary.opacity(0.85))
                .textSelection(.enabled)
            Spacer()
        }
    }
    
    private func batteryIcon(for level: Int) -> String {
        switch level {
        case 0...15: return "battery.0percent"
        case 16...35: return "battery.25percent"
        case 36...65: return "battery.50percent"
        case 66...85: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

private struct BluetoothHiddenMACRow: View {
    let label: String
    let value: String
    @State private var isHidden = true
    
    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.primary.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: 130, alignment: .leading)
            if value == "—" {
                Text("—")
                    .font(.system(size: 11))
                    .foregroundColor(.primary.opacity(0.85))
            } else {
                HStack(spacing: 6) {
                    if isHidden {
                        Text(String(repeating: "•", count: 11))
                            .font(.system(size: 11))
                            .foregroundColor(.primary.opacity(0.85))
                    } else {
                        Text(value)
                            .font(.system(size: 11))
                            .foregroundColor(.primary.opacity(0.85))
                            .textSelection(.enabled)
                    }
                    Button {
                        isHidden.toggle()
                    } label: {
                        Image(systemName: isHidden ? "eye.slash" : "eye")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
        }
    }
}
