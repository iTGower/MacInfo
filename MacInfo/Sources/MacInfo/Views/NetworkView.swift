import SwiftUI

struct NetworkView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @StateObject private var hw = NetworkHardwareViewModel()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(eyebrow: L("Оборудование / Подключения"), title: L("Сеть"), description: L("Скорость передачи данных и параметры сетевых интерфейсов."))
            
            HStack(alignment: .top, spacing: 16) {
                MetricCard(title: L("Загрузка"), icon: "arrow.down.circle", tint: Palette.cyan) {
                    Text(Fmt.rate(monitor.snapshot.network.download)).font(.system(size: 33, weight: .semibold, design: .rounded)).monospacedDigit()
                    Sparkline(points: monitor.downloadHistory, tint: Palette.cyan, ceiling: nil, height: 160)
                    DetailRow(title: L("Принято с запуска интерфейсов"), value: Fmt.bytes(monitor.snapshot.network.received))
                }
                MetricCard(title: L("Отправка"), icon: "arrow.up.circle", tint: Palette.purple) {
                    Text(Fmt.rate(monitor.snapshot.network.upload)).font(.system(size: 33, weight: .semibold, design: .rounded)).monospacedDigit()
                    Sparkline(points: monitor.uploadHistory, tint: Palette.purple, ceiling: nil, height: 160)
                    DetailRow(title: L("Отправлено с запуска интерфейсов"), value: Fmt.bytes(monitor.snapshot.network.sent))
                }
            }
            
            if !hw.interfaces.isEmpty {
                HStack {
                    Text(L("Сетевые интерфейсы"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        hw.reloadNetworkInterfaces()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
                
                ForEach(hw.interfaces) { item in
                    NetworkInterfaceCard(item: item)
                }
            }
            
            InfoNote(text: L("Показана сумма счётчиков активных интерфейсов Ethernet, Wi-Fi и сотовых модемов. Виртуальные VPN-интерфейсы исключены, чтобы не считать трафик дважды. Это скорость текущего трафика, а не тест скорости интернета."))
            
            Button(L("Настройки сети"), systemImage: "network") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") { NSWorkspace.shared.open(url) }
            }
        }
    }
}

private struct NetworkInterfaceCard: View {
    let item: NetworkInterfaceItem
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: item.systemIconName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(item.isPrimary ? Palette.cyan : .secondary)
                
                Text(item.name)
                    .font(.system(size: 14, weight: .bold))
                
                Text("(\(item.bsdName))")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                
                if item.isPrimary {
                    Text(L("Основной"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.green.opacity(0.15)))
                }
                
                Spacer()
                
                HStack(spacing: 6) {
                    Circle()
                        .fill(item.ipAddress.isEmpty ? Color.gray.opacity(0.6) : Color.green)
                        .frame(width: 8, height: 8)
                    Text(item.ipAddress.isEmpty ? L("Не подключено") : item.ipAddress)
                        .font(.system(size: 12, weight: .medium, design: item.ipAddress.isEmpty ? .default : .monospaced))
                        .foregroundStyle(item.ipAddress.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                }
            }
            
            Divider().opacity(0.3)
            
            if let controller = item.controller, !controller.isEmpty {
                let idsSuffix = item.controllerIDs.map { " (\($0))" } ?? ""
                DetailRow(title: L("Контроллер"), value: "\(controller)\(idsSuffix)")
            }
            
            if let driver = item.driver, !driver.isEmpty {
                HStack(spacing: 6) {
                    Text(L("Драйвер"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let builtIn = item.isBuiltIn {
                        Text(builtIn ? "Built-in" : "External")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(builtIn ? .green : .orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill((builtIn ? Color.green : Color.orange).opacity(0.15)))
                    }
                    Text(driver)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            
            DetailRow(title: L("Скорость канала"), value: item.linkSpeed)
            
            if !item.ipAddress.isEmpty {
                DetailRow(title: L("IPv4-адрес"), value: item.ipAddress)
                DetailRow(title: L("Маска подсети"), value: item.subnetMask)
                DetailRow(title: L("Маршрутизатор"), value: item.routerAddress)
                DetailRow(title: L("DNS-серверы"), value: item.dnsServers)
            }
            
            if item.ipv6Address != "—" {
                HiddenNetworkValueRow(title: L("IPv6-адрес"), value: item.ipv6Address)
            }
            
            HiddenNetworkValueRow(title: L("MAC-адрес"), value: item.macAddress)
            
            if item.interfaceType == "IEEE80211" {
                if let ssid = item.wifiSSID, !ssid.isEmpty {
                    DetailRow(title: L("Сеть Wi-Fi"), value: ssid)
                }
                if let phy = item.wifiPhyMode, !phy.isEmpty {
                    DetailRow(title: L("Режим Wi-Fi"), value: phy)
                }
                if let channel = item.wifiChannel, !channel.isEmpty {
                    DetailRow(title: L("Канал"), value: channel)
                }
                if let txRate = item.wifiTxRate, !txRate.isEmpty {
                    DetailRow(title: L("Скорость передачи"), value: txRate)
                }
                if let snr = item.wifiSignalNoise, !snr.isEmpty {
                    DetailRow(title: L("Сигнал / Шум"), value: snr)
                }
                if let cc = item.wifiCountryCode, !cc.isEmpty {
                    DetailRow(title: L("Код страны"), value: cc)
                }
                if let airDrop = item.isAirDropSupported {
                    DetailRow(title: "AirDrop / AWDL", value: airDrop ? L("Поддерживается") : L("Не поддерживается"))
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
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

struct GraphicsView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @State private var displays: [ConnectedDisplayItem] = []
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(eyebrow: L("Оборудование / GPU"), title: L("Графика и дисплеи"), description: L("Графический процессор, подключённые мониторы и параметры вывода изображения."))
            MetricCard(title: monitor.hardware.graphics, icon: "cpu", tint: Palette.cyan) {
                HStack(spacing: 40) {
                    MetricRing(value: monitor.snapshot.gpu, label: L("ЗАГРУЗКА GPU"), tint: Palette.cyan, size: 150)
                    VStack(spacing: 16) {
                        DetailRow(title: L("Графический процессор"), value: monitor.hardware.graphics)
                        DetailRow(title: L("Ядра GPU"), value: monitor.hardware.gpuCores ?? "—")
                        DetailRow(title: L("Максимальная температура GPU"), value: Fmt.temperature(monitor.snapshot.temperatures.filter { $0.group == "Графика" }.map(\.value).max()))
                        DetailRow(title: L("Данные загрузки"), value: monitor.snapshot.gpu != nil ? L("Доступны · IOKit") : L("Не предоставлены системой"))
                    }
                }
                Sparkline(points: monitor.gpuHistory, tint: Palette.cyan, height: 150)
            }
            
            if !displays.isEmpty {
                HStack {
                    Text(L("Подключённые дисплеи"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Настройки дисплеев"), systemImage: "display") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
                
                ForEach(displays) { display in
                    ConnectedDisplayCard(display: display)
                }
            }
            
            MetalInformationView()
            InfoNote(text: L("Загрузка GPU читается из статистики IOAccelerator. Доступность зависит от модели Mac и версии macOS. На системах с несколькими GPU здесь показана наибольшая из доступных загрузок."))
        }
        .task { displays = await Task.detached(priority: .userInitiated) { await DisplaysInspector.collect() }.value }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = DisplaysInspector.collect()
        }
    }
}

private struct ConnectedDisplayCard: View {
    let display: ConnectedDisplayItem
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: display.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.cyan)
                    .frame(width: 24)
                Text(display.name)
                    .font(.system(size: 14, weight: .bold))
                if display.isBuiltIn {
                    Text("Built-in")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.green.opacity(0.15)))
                }
                Spacer()
                Text("\(display.resolution) · \(display.refreshRate)")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if !display.details.isEmpty {
                Divider().opacity(0.3)
                ForEach(display.details) { item in
                    DetailRow(title: item.key, value: item.value)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}
