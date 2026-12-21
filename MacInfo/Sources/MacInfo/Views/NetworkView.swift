import AppKit
import SwiftUI

struct NetworkView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @StateObject private var hw = NetworkHardwareViewModel()
    @StateObject private var diag = NetworkDiagnosticsService()
    
    private var primaryRouter: String {
        hw.interfaces.first(where: { $0.isPrimary })?.routerAddress ?? "—"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(
                eyebrow: L("Оборудование / Подключения"),
                title: L("Сеть"),
                description: L("Скорость передачи данных, задержка соединения и управление сетевыми интерфейсами.")
            )
            
            HStack(alignment: .top, spacing: 16) {
                MetricCard(title: L("Загрузка"), icon: "arrow.down.circle", tint: Palette.cyan) {
                    Text(Fmt.rate(monitor.snapshot.network.download))
                        .font(.system(size: 33, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Sparkline(points: monitor.downloadHistory, tint: Palette.cyan, ceiling: nil, height: 140)
                    DetailRow(title: L("Принято с запуска интерфейсов"), value: Fmt.bytes(monitor.snapshot.network.received))
                }
                MetricCard(title: L("Отправка"), icon: "arrow.up.circle", tint: Palette.purple) {
                    Text(Fmt.rate(monitor.snapshot.network.upload))
                        .font(.system(size: 33, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Sparkline(points: monitor.uploadHistory, tint: Palette.purple, ceiling: nil, height: 140)
                    DetailRow(title: L("Отправлено с запуска интерфейсов"), value: Fmt.bytes(monitor.snapshot.network.sent))
                }
            }
            
            NetworkDiagnosticsCard(diag: diag)
            
            if !hw.interfaces.isEmpty {
                HStack {
                    Text(L("Сетевые интерфейсы"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        hw.reloadNetworkInterfaces()
                        diag.refreshServiceAndDNS()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
                
                ForEach(hw.interfaces) { item in
                    NetworkInterfaceCard(item: item, onMakePrimary: { hw.makePrimary(bsdName: item.bsdName) }, onDNSChanged: { diag.refreshServiceAndDNS() })
                }
            }
            
            InfoNote(text: L("Показана сумма счётчиков активных интерфейсов Ethernet, Wi-Fi и сотовых модемов. Виртуальные VPN-интерфейсы исключены, чтобы не считать трафик дважды. Это скорость текущего трафика, а не тест скорости интернета."))
            
            Button(L("Настройки сети"), systemImage: "network") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .onAppear {
            diag.start(routerIP: primaryRouter)
        }
        .onDisappear {
            diag.stop()
        }
        .onChange(of: primaryRouter) {
            diag.updateRouter(primaryRouter)
        }
    }
}

private struct NetworkDiagnosticsCard: View {
    @ObservedObject var diag: NetworkDiagnosticsService
    
    private var pingTint: Color {
        guard let ms = diag.internetPingMs else { return .red }
        if ms < 30 { return Palette.green }
        if ms < 85 { return Palette.orange }
        return .red
    }
    
    var body: some View {
        MetricCard(title: L("Диагностика и DNS"), icon: "waveform.path.ecg", tint: pingTint) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                if let ms = diag.internetPingMs {
                    Text(String(format: "%.1f ms", ms))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                } else {
                    Text(L("Нет ответа"))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.red)
                }
                
                Spacer()
                
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(L("Роутер")) (\(diag.routerIP)): \(diag.routerPingMs.map { String(format: "%.1f ms", $0) } ?? "—")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text("Jitter: \(String(format: "%.1f ms", diag.jitterMs))  ·  \(L("Потери")): \(String(format: "%.0f%%", diag.packetLossPercent))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            
            if diag.pingHistory.count >= 2 {
                Sparkline(points: diag.pingHistory, tint: pingTint, ceiling: nil, height: 85)
            }
            
            Divider().opacity(0.3)
            
            HStack(spacing: 10) {
                Text(L("Быстрый DNS"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                
                if !diag.activeServiceName.isEmpty {
                    Text("(\(diag.activeServiceName))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                if let msg = diag.statusMessage {
                    Text(msg)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.green)
                }
                
                Menu {
                    ForEach(DNSPreset.allCases) { preset in
                        Button {
                            diag.applyDNS(preset)
                        } label: {
                            HStack {
                                Text(preset.title)
                                if diag.activeDNSPreset == preset {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if diag.isApplyingDNS {
                            ProgressView().controlSize(.mini)
                        }
                        Text(diag.activeDNSPreset.title)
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
                .disabled(diag.activeServiceName.isEmpty || diag.isApplyingDNS)
                
                Button {
                    diag.flushDNSCache()
                } label: {
                    Label(L("Сбросить DNS-кэш"), systemImage: "arrow.triangle.2.circlepath")
                }
                .controlSize(.small)
                .disabled(diag.isApplyingDNS)
            }
        }
    }
}

private struct NetworkInterfaceCard: View {
    let item: NetworkInterfaceItem
    var onMakePrimary: (() -> Void)?
    var onDNSChanged: (() -> Void)?
    @State private var isExpanded: Bool = false

    private var hasRoutedIP: Bool { !item.ipAddress.isEmpty }
    private var isUSBConnected: Bool { item.ipAddress.isEmpty && item.isLinkActive }
    private var isActive: Bool { hasRoutedIP || isUSBConnected }
    private var showsDuplicateBSD: Bool { item.name.contains("(\(item.bsdName))") }
    private var localizedTypeName: String {
        let lower = item.name.lowercased()
        if lower.contains("ipad") { return "iPad USB" }
        if lower.contains("iphone") { return "iPhone USB" }
        if lower.contains("thunderbolt") || item.interfaceType == "Bridge" { return "Thunderbolt Bridge" }
        switch item.interfaceType {
        case "IEEE80211": return "Wi-Fi"
        case "Ethernet": return "Ethernet"
        case "Bluetooth": return "Bluetooth PAN"
        default: return item.interfaceType
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: item.systemIconName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isActive ? Palette.cyan : .secondary)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(item.name).font(.system(size: 14, weight: .bold))
                        if !showsDuplicateBSD {
                            Text("(\(item.bsdName))").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 5) {
                        Circle().fill(isActive ? Color.green : Color.gray.opacity(0.6)).frame(width: 7, height: 7)
                        Text(hasRoutedIP ? L("Подключено") : (isUSBConnected ? L("Подключено по USB") : L("Не подключено"))).font(.system(size: 11)).foregroundStyle(.secondary)
                        if hasRoutedIP {
                            Text("· \(item.ipAddress)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if item.isPrimary {
                    Text(L("Основное подключение"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.15)))
                } else if hasRoutedIP {
                    Button { onMakePrimary?() } label: {
                        Text(L("Сделать основным")).font(.system(size: 11, weight: .semibold))
                    }.buttonStyle(.bordered).controlSize(.small)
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
                DetailRow(title: L("Тип"), value: localizedTypeName)
                DetailRow(title: L("Интерфейс"), value: item.bsdName)
                if let controller = item.controller, !controller.isEmpty {
                    let idsSuffix = item.controllerIDs.map { " (\($0))" } ?? ""
                    DetailRow(title: L("Контроллер"), value: "\(controller)\(idsSuffix)")
                }
                if let driver = item.driver, !driver.isEmpty {
                    HStack(spacing: 6) {
                        Text(L("Драйвер")).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        if let builtIn = item.isBuiltIn {
                            Text(builtIn ? "Built-in" : "External")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(builtIn ? .green : .orange)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill((builtIn ? Color.green : Color.orange).opacity(0.15)))
                        }
                        Text(driver).font(.system(size: 12, weight: .medium, design: .monospaced)).textSelection(.enabled)
                    }
                }
                DetailRow(title: L("Скорость канала"), value: item.linkSpeed)
                if hasRoutedIP {
                    if !item.configMethod.isEmpty { DetailRow(title: L("Настройка IPv4"), value: item.configMethod) }
                    DetailRow(title: L("IPv4-адрес"), value: item.ipAddress)
                    DetailRow(title: L("Маска подсети"), value: item.subnetMask)
                    DetailRow(title: L("Маршрутизатор"), value: item.routerAddress)
                    DetailRow(title: L("DNS-серверы"), value: item.dnsServers)
                }
                if item.ipv6Address != "—" { HiddenNetworkValueRow(title: L("IPv6-адрес"), value: item.ipv6Address) }
                HiddenNetworkValueRow(title: L("MAC-адрес"), value: item.macAddress)
                if item.interfaceType == "IEEE80211" {
                    if let ssid = item.wifiSSID, !ssid.isEmpty {
                        DetailRow(title: L("Сеть Wi-Fi"), value: ssid)
                        WiFiPasswordRow(ssid: ssid)
                    }
                    if let phy = item.wifiPhyMode, !phy.isEmpty { DetailRow(title: L("Режим Wi-Fi"), value: phy) }
                    if let channel = item.wifiChannel, !channel.isEmpty { DetailRow(title: L("Канал"), value: channel) }
                    if let txRate = item.wifiTxRate, !txRate.isEmpty { DetailRow(title: L("Скорость передачи"), value: txRate) }
                    if let snr = item.wifiSignalNoise, !snr.isEmpty { DetailRow(title: L("Сигнал / Шум"), value: snr) }
                    if let cc = item.wifiCountryCode, !cc.isEmpty { DetailRow(title: L("Код страны"), value: cc) }
                    if let airDrop = item.isAirDropSupported {
                        DetailRow(title: "AirDrop / AWDL", value: airDrop ? L("Поддерживается") : L("Не поддерживается"))
                    }
                }
            }
        }
        .padding(14)
        .opacity(isActive || isExpanded ? 1.0 : 0.62)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(NSColor.controlBackgroundColor).opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 1))
        .onAppear { isExpanded = isActive }
        .onChange(of: isActive) { _, active in isExpanded = active }
    }
}
private struct WiFiPasswordRow: View {
    let ssid: String
    @State private var password: String?
    @State private var isRevealed = false
    @State private var copied = false
    var body: some View {
        HStack(spacing: 8) {
            Text(L("Пароль Wi-Fi"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if copied {
                Text(L("Скопировано"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
            }
            if isRevealed, let password {
                Text(password)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(password, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Text(String(repeating: "•", count: 10))
                    .font(.system(size: 12, weight: .medium))
            }
            Button {
                if isRevealed {
                    isRevealed = false
                } else if password != nil {
                    isRevealed = true
                } else {
                    Task {
                        let pw = await Task.detached(priority: .userInitiated) {
                            NetworkDiagnosticsService.fetchWiFiPassword(ssid: ssid)
                        }.value
                        if let pw {
                            password = pw
                            isRevealed = true
                        }
                    }
                }
            } label: {
                Image(systemName: isRevealed ? "eye" : "eye.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}
private struct HiddenNetworkValueRow: View {
    let title: String
    let value: String
    @State private var isHidden = true
    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if value == "—" {
                Text("—")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
            } else {
                if isHidden {
                    Text(String(repeating: "•", count: 11))
                        .font(.system(size: 12, weight: .medium))
                } else {
                    Text(value)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .textSelection(.enabled)
                }
                Button {
                    isHidden.toggle()
                } label: {
                    Image(systemName: isHidden ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
