import SwiftUI

struct USBView: View {
    @StateObject private var viewModel = USBViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("USB")
                        .font(.system(size: 26, weight: .bold))
                    Text(L("Контроллеры, шины и подключённые USB-устройства"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 10) {
                    Button {
                        viewModel.reload()
                    } label: {
                        Label(L("Обновить"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isRefreshing)

                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app"))
                    } label: {
                        Label(L("Отчёт о системе"), systemImage: "info.circle")
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let msg = viewModel.statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(msg).font(.system(size: 12))
                    Spacer()
                    Button { viewModel.statusMessage = nil } label: {
                        Image(systemName: "xmark").font(.caption2)
                    }.buttonStyle(.plain)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.12)))
            }

            if !viewModel.controllers.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "cpu.fill").foregroundStyle(Palette.cyan)
                        Text(L("Контроллеры USB"))
                            .font(.system(size: 15, weight: .bold))
                        Spacer()
                        Text("\(viewModel.controllers.count)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(viewModel.controllers) { ctrl in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(ctrl.name).font(.system(size: 13, weight: .semibold))
                                Spacer()
                                if !ctrl.busNumber.isEmpty {
                                    Text("Bus \(ctrl.busNumber)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if !ctrl.driver.isEmpty {
                                usbDetailRow(label: L("Драйвер"), value: ctrl.driver)
                            }
                            if !ctrl.pciDeviceID.isEmpty || !ctrl.pciVendorID.isEmpty {
                                usbDetailRow(label: "PCI ID", value: "\(ctrl.pciVendorID) : \(ctrl.pciDeviceID)")
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(NSColor.controlBackgroundColor).opacity(0.45)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "cable.connector").foregroundStyle(Palette.cyan)
                    Text(L("Подключённые устройства USB"))
                        .font(.system(size: 15, weight: .bold))
                    Spacer()
                    Text("\(viewModel.devices.count)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if viewModel.devices.isEmpty {
                    Text(L("Внешние USB-устройства не подключены"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    ForEach(viewModel.devices) { device in
                        USBDeviceCard(device: device) { path in
                            viewModel.ejectVolume(at: path)
                        }
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(NSColor.controlBackgroundColor).opacity(0.45)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 1))
        }
    }

    private func usbDetailRow(label: String, value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, weight: .medium, design: .monospaced)).textSelection(.enabled)
        }
    }
}

private struct USBDeviceCard: View {
    let device: USBDeviceItem
    var onEject: (String) -> Void
    @State private var isExpanded: Bool = true
    @State private var showSerial: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: device.systemIconName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.cyan)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name).font(.system(size: 14, weight: .bold))
                    HStack(spacing: 6) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        if !device.manufacturer.isEmpty {
                            Text(device.manufacturer).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        if !device.speed.isEmpty {
                            Text("· \(device.speed)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if let mount = device.mountPath {
                    Button {
                        onEject(mount)
                    } label: {
                        Label(L("Извлечь"), systemImage: "eject.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() } }

            if isExpanded {
                Divider().opacity(0.3)
                if !device.busName.isEmpty { row(L("Шина"), device.busName)
                if let usbPort = device.usbPortPath, !usbPort.isEmpty {
                    HStack(spacing: 6) {
                        Text(L("USB-порт"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let connector = device.usbConnectorType {
                            let isInternal = (connector == 255)
                            let label: String = {
                                switch connector {
                                case 255: return L("Внутренний")
                                case 0: return "Type-A"
                                case 3: return "USB-C"
                                case 8, 9, 10: return "USB-C"
                                default: return L("Внешний")
                                }
                            }()
                            Text("\(label) (\(connector))")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(isInternal ? .green : .orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill((isInternal ? Color.green : Color.orange).opacity(0.15)))
                        }
                        Text(usbPort)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .textSelection(.enabled)
                    }
                } }
                row("Vendor / Product ID", device.vendorProductDisplay)
                if !device.locationID.isEmpty { row(L("Расположение"), device.locationID) }
                if !device.bcdDevice.isEmpty { row(L("Версия прошивки"), device.bcdDevice) }
                if !device.currentRequired.isEmpty {
                    let powerText = device.currentAvailable.isEmpty ? device.currentRequired : "\(device.currentRequired) / \(device.currentAvailable)"
                    row(L("Питание"), powerText)
                }
                if let vol = device.volumeName ?? device.mountPath { row(L("Том"), vol) }
                if !device.serialNumber.isEmpty {
                    HStack(spacing: 6) {
                        Text(L("Серийный номер")).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Text(showSerial ? device.serialNumber : "••••••••••••")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .textSelection(.enabled)
                        Button { showSerial.toggle() } label: {
                            Image(systemName: showSerial ? "eye.slash" : "eye").font(.system(size: 11)).foregroundStyle(.secondary)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, weight: .medium, design: .monospaced)).textSelection(.enabled)
        }
    }
}

