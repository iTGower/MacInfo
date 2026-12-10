import SwiftUI

struct StorageView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @State private var devices: [StorageDevice] = []
    @State private var selected: String?
    @State private var section = "info"
    @State private var scanning = false
    @State private var health: NVMeHealth?
    @State private var readingHealth = false
    private let service = StorageService()
    private var current: StorageDevice? { devices.first { $0.id == selected } }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(eyebrow: L("Оборудование / Диски"), title: L("Накопители"), description: L("Физические диски, APFS, состояние и производительность."))
            HStack {
                Picker(L("Накопитель"), selection: $selected) {
                    ForEach(devices) { Text("\($0.name) · \($0.id)").tag(Optional($0.id)) }
                }.frame(maxWidth: 480)
                Spacer()
                Button(L("Обновить список"), systemImage: "arrow.clockwise") { Task { await scan() } }.disabled(scanning)
            }
            if scanning { ProgressView(L("Чтение накопителей…")) }
            if let disk = current {
                MetricCard(title: disk.name, icon: "internaldrive", tint: Palette.orange, subtitle: disk.id) {
                    HStack {
                        Text(Fmt.bytes(disk.bytes)).font(.system(size: 30, weight: .semibold, design: .rounded))
                        Spacer()
                        Text(disk.bus ?? "—").foregroundStyle(.primary.opacity(0.45))
                    }
                }
                Picker(L("Раздел"), selection: $section) {
                    Text(L("Информация")).tag("info")
                    Text(L("Состояние")).tag("health")
                    Text(L("Статистика")).tag("stats")
                    Text(L("Тест скорости")).tag("benchmark")
                }.pickerStyle(.segmented)
                switch section {
                case "health": healthPanel(disk)
                case "stats": statistics(disk)
                case "benchmark": BenchmarkView()
                default: information(disk)
                }
            }
            MountedVolumesSection()
            InfoNote(text: L("Тома APFS могут совместно использовать один контейнер. Свободное место показано без учёта пространства, которое macOS может дополнительно освободить из кэша и снимков."))
            Button(L("Открыть Дисковую утилиту"), systemImage: "externaldrive") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app")) }
        }.task { await scan() }
            .task(id: selected) {
                health = nil
                guard let id = selected else { return }; readingHealth = true
                let value = await service.health(disk: id)
                if selected == id { health = value; readingHealth = false }
            }
    }
    private func scan() async {
        guard !scanning else { return }; scanning = true
        devices = await service.inventory(); scanning = false
        if !devices.contains(where: { $0.id == selected }) { selected = devices.first?.id }
    }
    private func information(_ disk: StorageDevice) -> some View {
        VStack(spacing: 16) {
            MetricCard(title: L("Информация"), icon: "info.circle", tint: Palette.orange) {
                DetailRow(title: L("Интерфейс"), value: disk.bus ?? "—")
                DetailRow(title: L("Расположение"), value: disk.internalDevice.map { $0 ? L("Встроенный") : L("Внешний") } ?? "—")
                DetailRow(title: L("Тип"), value: disk.solidState.map { $0 ? "SSD" : "HDD" } ?? "—")
                DetailRow(title: L("Размер блока"), value: disk.blockSize.map { "\($0) B" } ?? "—")
                DetailRow(title: L("Съёмный"), value: yesNo(disk.removable))
                DetailRow(title: L("Запись разрешена"), value: yesNo(disk.writable))
                DetailRow(title: "S.M.A.R.T.", value: disk.smart ?? "—")
            }
            MetricCard(title: L("Разделы и контейнеры APFS"), icon: "square.stack.3d.up", tint: Palette.purple) {
                OutlineGroup(disk.contents, children: \.outlineChildren) { node in
                    HStack {
                        Image(systemName: node.children.isEmpty ? "internaldrive" : "folder").foregroundStyle(Palette.purple)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(node.name).font(.system(size: 12, weight: .medium))
                            Text("\(L10n.translate(node.kind)) · \(node.id)").font(.system(size: 9)).foregroundStyle(.primary.opacity(0.45))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(Fmt.bytes(node.bytes)).font(.system(size: 11))
                            if let free = node.free { Text(L("\(Fmt.bytes(free)) свободно")).font(.system(size: 9)).foregroundStyle(.primary.opacity(0.45)) }
                        }
                    }.padding(.vertical, 7)
                }
                Text(L("Размер тома APFS — занятые данные; размер контейнера — общая ёмкость. Эти значения не складываются.")).font(.system(size: 10)).foregroundStyle(.primary.opacity(0.45))
            }
        }
    }
    private func healthPanel(_ disk: StorageDevice) -> some View {
        VStack(spacing: 16) {
            MetricCard(title: L("Состояние накопителя"), icon: "heart", tint: Palette.pink) {
                DetailRow(title: "S.M.A.R.T. · macOS", value: disk.smart ?? L("Недоступен"))
                if readingHealth { ProgressView() }
                else if let health {
                    DetailRow(title: L("Оценка оставшегося ресурса"), value: Fmt.percent(health.estimatedRemaining))
                    DetailRow(title: L("Температура"), value: Fmt.temperature(health.temperature))
                    DetailRow(title: L("Проверка SMART"), value: health.passed.map { $0 ? L("Пройдена") : L("Есть предупреждения") } ?? "—")
                    Divider()
                    ForEach(health.attributes) { attribute in
                        DetailRow(title: L10n.translate(attribute.title), value: attribute.unit == "bytes" ? Fmt.bytes(attribute.value) : attribute.unit == "°C" ? Fmt.temperature(attribute.value) : "\(attribute.value.formatted(.number.locale(L10n.locale))) \(attribute.unit)")
                    }
                    Text(L("Источник: установленный smartctl. Ресурс рассчитан как 100 − Percentage Used и не является гарантией срока службы.")).font(.system(size: 10)).foregroundStyle(.primary.opacity(0.45))
                } else {
                    InfoNote(text: L("Подробные NVMe SMART доступны через установленный smartctl при разрешённом чтении устройства. Встроенный источник macOS сообщает только общий статус. Отсутствующие значения не заменяются нулями."))
                }
            }
        }
    }
    private func statistics(_ disk: StorageDevice) -> some View {
        let io = monitor.snapshot.diskIO.first { $0.id == disk.id }
        return MetricCard(title: L("Ввод-вывод"), icon: "chart.xyaxis.line", tint: Palette.blue) {
            DetailRow(title: L("Чтение"), value: Fmt.rate(io?.readRate))
            Sparkline(points: monitor.diskReadHistory[disk.id] ?? [], tint: Palette.blue, ceiling: nil, height: 100)
            DetailRow(title: L("Запись"), value: Fmt.rate(io?.writeRate))
            Sparkline(points: monitor.diskWriteHistory[disk.id] ?? [], tint: Palette.purple, ceiling: nil, height: 100)
            DetailRow(title: L("Прочитано с подключения"), value: io.map { Fmt.bytes($0.read) } ?? "—")
            DetailRow(title: L("Записано с подключения"), value: io.map { Fmt.bytes($0.written) } ?? "—")
            Text(L("Счётчики IOBlockStorageDriver относятся к текущему подключению устройства, а не ко всему сроку службы SSD.")).font(.system(size: 10)).foregroundStyle(.primary.opacity(0.45))
        }
    }
    private func yesNo(_ value: Bool?) -> String { value.map { $0 ? L("Да") : L("Нет") } ?? "—" }
}

struct BenchmarkView: View {
    @State private var folder = FileManager.default.temporaryDirectory
    @State private var size = 256
    @State private var running = false
    @State private var task: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var stage = ""
    @State private var result: BenchmarkResult?
    @State private var message: String?
    private let service = DiskBenchmark()
    var body: some View {
        MetricCard(title: L("Тест скорости"), icon: "speedometer", tint: Palette.orange) {
            Text(L("Тестируется диск выбранной папки. Записывается и читается один временный файл; кэш файлов отключён. Файл удаляется после завершения или отмены.")).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.45))
            HStack {
                Text(folder.path).font(.system(size: 10, design: .monospaced)).lineLimit(2).textSelection(.enabled)
                Spacer()
                Button(L("Выбрать папку…"), action: chooseFolder).disabled(running)
            }
            Picker(L("Размер теста"), selection: $size) { ForEach([64, 256, 1024], id: \.self) { Text("\($0) MB").tag($0) } }.disabled(running)
            if running {
                ProgressView(L10n.translate(stage), value: progress)
                Button(L("Отмена")) { task?.cancel() }
            } else { Button(L("Начать тест"), systemImage: "play.fill", action: start).buttonStyle(.borderedProminent) }
            if let result {
                DetailRow(title: L("Чтение"), value: Fmt.rate(result.readBytesPerSecond), tint: Palette.blue)
                DetailRow(title: L("Запись"), value: Fmt.rate(result.writeBytesPerSecond), tint: Palette.purple)
            }
            if let message { Text(message).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.45)) }
        }.onDisappear { task?.cancel() }
    }
    private func chooseFolder() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { folder = url; result = nil }
    }
    private func start() {
        guard !running else { return }; running = true; progress = 0; result = nil; message = nil
        let target = folder, megabytes = size
        task = Task {
            do {
                result = try await service.run(at: target, megabytes: megabytes) { value in
                    await MainActor.run { progress = value.fraction; stage = value.stage }
                }
            } catch is CancellationError { message = L("Тест отменён. Временный файл удалён.") }
            catch { message = error.localizedDescription }
            running = false
        }
    }
}

struct TrimView: View {
    @EnvironmentObject private var monitor: MonitorStore
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(eyebrow: L("Утилиты / SSD"), title: L("Поддержка TRIM"), description: L("Информация о команде освобождения блоков твердотельного накопителя."))
            MetricCard(title: L("Встроенный SSD"), icon: "square.grid.3x3", tint: Palette.green) {
                HStack(spacing: 24) {
                    Image(systemName: "internaldrive").font(.system(size: 58, weight: .ultraLight)).foregroundStyle(Palette.green)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(monitor.hardware.diskModel ?? L("Накопитель Mac")).font(.system(size: 21, weight: .semibold))
                        Text(monitor.hardware.trim.map { $0 ? L("TRIM поддерживается") : L("Поддержка TRIM не обнаружена") } ?? L("Система не предоставила статус TRIM"))
                            .font(.system(size: 13)).foregroundStyle(.primary.opacity(0.45))
                    }
                }.padding(.vertical, 15)
            }
            InfoNote(text: L("TRIM сообщает SSD, какие блоки больше не используются. Статус читается из системного отчёта NVMe. В этой версии приложение показывает доступную информацию и не изменяет конфигурацию драйверов."))
        }
    }
}

private struct MountedVolumesSection: View {
    @State private var volumes: [MountedVolumeCardModel] = []
    @State private var isExpanded = true
    
    var body: some View {
        DisclosureGroup(L("Подключённые тома"), isExpanded: $isExpanded) {
            VStack(spacing: 12) {
                ForEach(volumes) { vol in
                    MountedVolumeDetailCard(volume: vol, onReload: { Task { await reload() } })
                }
            }
            .padding(.top, 8)
        }
        .task { await reload() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            Task { await reload() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            Task { await reload() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didRenameVolumeNotification)) { _ in
            Task { await reload() }
        }
    }
    
    private func reload() async {
        volumes = await Task.detached(priority: .userInitiated) {
            StorageVolumeInspector.collectVolumes()
        }.value
    }
}

private struct MountedVolumeDetailCard: View {
    let volume: MountedVolumeCardModel
    let onReload: () -> Void
    
    @State private var showHardware = false
    @State private var hwRows: [StorageDetailRowItem]?
    @State private var efiInfo: EFIPartitionInfo?
    @State private var isProcessingEFI = false
    @State private var isEjecting = false
    @State private var errorMessage: String?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: volume.isDiskImage ? "opticaldisc" : (volume.isInternal ? "internaldrive" : "externaldrive"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.orange)
                
                Text(volume.name)
                    .font(.system(size: 14, weight: .bold))
                
                Text(volume.filesystem)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                
                if let sys = volume.installedSystem {
                    Text(sys)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.cyan)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Palette.cyan.opacity(0.15)))
                }
                
                Spacer()
                
                if volume.isEjectable {
                    Button {
                        ejectVolume()
                    } label: {
                        HStack(spacing: 4) {
                            if isEjecting { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "eject.fill").font(.system(size: 10)) }
                            Text(L("Извлечь"))
                        }
                    }
                    .controlSize(.small)
                    .disabled(isEjecting)
                }
            }
            
            DetailRow(title: L("Точка монтирования"), value: volume.id)
            if !volume.protocolName.isEmpty {
                DetailRow(title: L("Протокол"), value: volume.protocolName)
            }
            DetailRow(title: L("Объём тома"), value: Fmt.bytes(volume.total))
            Meter(value: volume.percentage, tint: Palette.orange)
            DetailRow(title: L("Свободно"), value: Fmt.bytes(volume.free), tint: Palette.green)
            
            HStack(spacing: 8) {
                Button(L("Открыть в Finder")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: volume.id))
                }
                .controlSize(.small)
                
                Button(showHardware ? L("Скрыть детали диска") : L("Детали диска и EFI")) {
                    showHardware.toggle()
                    if showHardware { loadHardwareDetails() }
                }
                .controlSize(.small)
            }
            
            if showHardware {
                Divider().opacity(0.3)
                if let rows = hwRows {
                    ForEach(rows) { row in
                        DetailRow(title: localizeHWKey(row.key), value: localizeHWVal(row.value))
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Чтение параметров диска…"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                
                if let efi = efiInfo {
                    Divider().opacity(0.3)
                    HStack(spacing: 8) {
                        Text("EFI (\(efi.bsdName))")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let mp = efi.mountPoint {
                            Button {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: mp)
                            } label: {
                                Label(L("Показать в Finder"), systemImage: "folder")
                            }
                            .controlSize(.small)
                        }
                        Button {
                            toggleEFI(efi)
                        } label: {
                            HStack(spacing: 4) {
                                if isProcessingEFI { ProgressView().controlSize(.mini) }
                                Text(efi.isMounted ? L("Отмонтировать EFI") : L("Смонтировать EFI"))
                            }
                        }
                        .controlSize(.small)
                        .disabled(isProcessingEFI)
                    }
                }
            }
            
            if let err = errorMessage {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
    
    private func loadHardwareDetails() {
        let mp = volume.id
        Task {
            async let hw = Task.detached(priority: .userInitiated) {
                StorageVolumeInspector.inspectHardware(mountPoint: mp)
            }.value
            async let efi = Task.detached(priority: .userInitiated) {
                StorageVolumeInspector.efiPartition(forMountPoint: mp)
            }.value
            hwRows = await hw
            efiInfo = await efi
        }
    }
    
    private func toggleEFI(_ efi: EFIPartitionInfo) {
        guard !isProcessingEFI else { return }
        isProcessingEFI = true
        errorMessage = nil
        let mp = volume.id
        Task {
            do {
                if efi.isMounted { try await StorageVolumeInspector.unmountEFI(efi) }
                else { try await StorageVolumeInspector.mountEFI(efi) }
            } catch is CancellationError {
            } catch { errorMessage = error.localizedDescription }
            efiInfo = await Task.detached(priority: .userInitiated) {
                StorageVolumeInspector.efiPartition(forMountPoint: mp)
            }.value
            isProcessingEFI = false
        }
    }
    
    private func ejectVolume() {
        guard !isEjecting else { return }
        isEjecting = true
        errorMessage = nil
        let mp = volume.id
        Task {
            do {
                try await StorageVolumeInspector.eject(mountPoint: mp)
                onReload()
            } catch { errorMessage = error.localizedDescription }
            isEjecting = false
        }
    }
    
    private func localizeHWKey(_ key: String) -> String {
        switch key {
        case "Model": return L("Модель")
        case "Vendor": return L("Производитель")
        case "Firmware": return L("Прошивка")
        case "Serial Number": return L("Серийный номер")
        case "Medium Type": return L("Тип носителя")
        case "Bus Speed": return L("Скорость шины")
        case "TRIM Support": return L("Поддержка TRIM")
        case "Block Size": return L("Размер блока")
        default: return key
        }
    }
    
    private func localizeHWVal(_ val: String) -> String {
        switch val {
        case "Yes": return L("Да")
        case "No": return L("Нет")
        default: return val
        }
    }
}
private func localizeHWKey(_ key: String) -> String {
    switch key {
    case "Model": return L("Модель")
    case "Vendor": return L("Производитель")
    case "Firmware": return L("Прошивка")
    case "Serial Number": return L("Серийный номер")
    case "Medium Type": return L("Тип носителя")
    case "Bus Speed": return L("Скорость шины")
    case "TRIM Support": return L("Поддержка TRIM")
    case "Block Size": return L("Размер блока")
    default: return key
    }
}

private func localizeHWVal(_ val: String) -> String {
    switch val {
    case "Yes": return L("Да")
    case "No": return L("Нет")
    default: return val
    }
}
