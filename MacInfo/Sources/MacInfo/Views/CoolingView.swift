import SwiftUI
import Charts

struct CoolingView: View {
    @EnvironmentObject private var monitor: MonitorStore
    @StateObject private var fanControl = FanControlStore.shared
    @State private var query = ""
    @State private var isShowingFanSettings = false
    
    private var groups: [String] { Array(Set(monitor.snapshot.temperatures.map(\.group))).sorted() }
    
    private var maxSystemTemp: Double {
        monitor.snapshot.cpuTemperature ?? 45.0
    }
    
    private var modeSubtitle: String {
            switch fanControl.controlMode {
            case .auto: return L("Авто").uppercased() + " · macOS"
            case .constant: return L("Вручную").uppercased() + " · \(Int(fanControl.constantPercent))%"
            case .curve: return L("Кривая").uppercased()
            }
        }
    
    var body: some View {
        let activeFans = monitor.snapshot.fans.filter { $0.current > 0 || ($0.maximum ?? 0) > 0 }
        
        VStack(alignment: .leading, spacing: 20) {
            PageHeading(
                eyebrow: L("Оборудование / Температура"),
                title: L("Охлаждение"),
                description: L("Обороты вентиляторов, управление кривой и температурные датчики вашего Mac.")
            )
            
            if !activeFans.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 310))], spacing: 16) {
                    ForEach(Array(activeFans.enumerated()), id: \.element.id) { index, fan in
                        let displayTitle = activeFans.count == 1 ? L("Вентилятор") : L("Вентилятор \(index + 1)")
                        MetricCard(title: displayTitle, icon: "fanblades", tint: Palette.cyan, subtitle: modeSubtitle) {
                            HStack {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("\(Int(fan.current))")
                                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                    Text(L("оборотов в минуту"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.primary.opacity(0.45))
                                }
                                Spacer()
                                
                                Button {
                                    isShowingFanSettings = true
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "slider.horizontal.3")
                                        Text(L("Настроить"))
                                    }
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help(L("Управление скоростью вентилятора"))
                            }
                            
                            Sparkline(points: monitor.fanHistory[fan.id] ?? [], tint: Palette.cyan, ceiling: fan.maximum, height: 66)
                            
                            HStack {
                                Text(L("Мин. \(fan.minimum.map { String(Int($0)) } ?? "—")"))
                                Spacer()
                                Text(L("Макс. \(fan.maximum.map { String(Int($0)) } ?? "—") RPM"))
                            }
                            .font(.system(size: 10))
                            .foregroundStyle(.primary.opacity(0.45))
                        }
                    }
                }
                
            } else {
                InfoNote(
                    text: L("SMC не предоставил данные вентиляторов. На Mac с пассивным охлаждением вентиляторов нет; на других моделях доступ может быть ограничен системой."),
                    icon: "fanblades"
                )
            }
            
            HStack {
                Text(L("Температурные датчики")).font(.system(size: 18, weight: .semibold))
                Text("\(monitor.snapshot.temperatures.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.45))
                    .padding(6)
                    .background(Palette.card, in: Capsule())
                Spacer()
                TextField(L("Поиск датчика…"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            .padding(.top, 8)
            
            if monitor.snapshot.temperatures.isEmpty {
                MetricCard(title: L("Доступ к датчикам"), icon: "thermometer.medium", tint: Palette.orange) {
                    EmptyState(
                        icon: "thermometer.medium",
                        title: L("Датчики SMC недоступны"),
                        text: L("Этот Mac или текущая среда не предоставляют температурные значения через AppleSMC. Загрузка CPU, память и батарея продолжают отслеживаться.")
                    )
                    DetailRow(
                        title: L("Тепловое состояние macOS"),
                        value: [L("Нормальное"), L("Умеренное"), L("Высокое"), L("Критическое")][min(3, monitor.snapshot.thermalState)]
                    )
                    if let temperature = monitor.snapshot.battery.temperature {
                        DetailRow(title: L("Температура батареи · IOKit"), value: Fmt.temperature(temperature))
                    }
                }
            } else {
                ForEach(groups, id: \.self) { group in
                    let sensors = monitor.snapshot.temperatures.filter {
                        $0.group == group && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.key.localizedCaseInsensitiveContains(query))
                    }
                    if !sensors.isEmpty {
                        MetricCard(title: group, icon: "thermometer.medium", tint: group == "Процессор" ? Palette.green : Palette.blue) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: 22) {
                                ForEach(sensors) { sensor in
                                    VStack(alignment: .leading, spacing: 9) {
                                        HStack {
                                            Text(sensor.name).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.45))
                                            Spacer()
                                            Text(Fmt.temperature(sensor.value))
                                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        }
                                        Sparkline(
                                            points: monitor.temperatureHistory[sensor.id] ?? [],
                                            tint: sensor.value > 85 ? Palette.orange : group == "Процессор" ? Palette.green : Palette.blue,
                                            ceiling: 110,
                                            height: 42
                                        )
                                        Text(sensor.key).font(.system(size: 9, design: .monospaced)).foregroundStyle(.primary.opacity(0.45))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            
            InfoNote(
                text: fanControl.controlMode == .auto
                ? L("Охлаждением управляет macOS. Нажмите «Настроить» на карточке вентилятора для ручного режима или кривой.")
                : L("Активен пользовательский профиль охлаждения MacSense. При закрытии приложения управление вернётся в режим Авто.")
            )
        }
        .sheet(isPresented: $isShowingFanSettings) {
            MacSenseFanControlSheet(fanControl: fanControl, fans: monitor.snapshot.fans, maxTemp: maxSystemTemp)
        }
    }
}

struct MacSenseFanControlSheet: View {
    @ObservedObject var fanControl: FanControlStore
    let fans: [FanReading]
    let maxTemp: Double
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(L("Управление охлаждением"))
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button(L("Готово")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            
            HStack(spacing: 12) {
                Text(L("Режим"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Picker("", selection: $fanControl.controlMode) {
                    ForEach(FanControlMode.allCases) { mode in
                        Text(mode.localizedName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: fanControl.controlMode) { _, newMode in
                    fanControl.sync(fans: fans, maxTemp: maxTemp, forceAutoReset: newMode == .auto)
                }
            }
            
            if let error = fanControl.helperStatusError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.orange)
            }
            
            if fanControl.controlMode == .auto {
                Text(L("Скорость вентиляторов автоматически регулируется системой macOS."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 24)
                
            } else if fanControl.controlMode == .constant {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L("Фиксированная скорость"))
                            .font(.system(size: 13))
                        Spacer()
                        Text("\(Int(fanControl.constantPercent))%")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    Slider(value: $fanControl.constantPercent, in: 0...100, step: 5)
                        .onChange(of: fanControl.constantPercent) { _, _ in
                            fanControl.sync(fans: fans, maxTemp: maxTemp)
                        }
                }
                .padding(.vertical, 14)
                
            } else if fanControl.controlMode == .curve {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        ForEach(FanCurvePreset.allCases) { preset in
                            let isSelected = fanControl.activePreset == preset
                            Button {
                                fanControl.applyPreset(preset, fans: fans, maxTemp: maxTemp)
                            } label: {
                                Label(preset.title, systemImage: preset.icon)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? Palette.blue.opacity(0.25) : Color.primary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .foregroundStyle(isSelected ? Palette.blue : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    
                    Chart(fanControl.curvePoints.sorted { $0.temp < $1.temp }) { point in
                        LineMark(
                            x: .value(L("Температура"), point.temp),
                            y: .value(L("Скорость"), point.speed)
                        )
                        .foregroundStyle(Palette.blue)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        
                        PointMark(
                            x: .value(L("Температура"), point.temp),
                            y: .value(L("Скорость"), point.speed)
                        )
                        .foregroundStyle(Palette.orange)
                    }
                    .id(fanControl.activePreset)
                    .chartXScale(domain: 35...100)
                    .chartYScale(domain: 0...100)
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: Array(stride(from: 0, through: 100, by: 25)))
                    }
                    .chartXAxis {
                        AxisMarks(values: Array(stride(from: 40, through: 100, by: 15)))
                    }
                    .frame(height: 150)
                    
                    VStack(spacing: 10) {
                        ForEach($fanControl.curvePoints) { $point in
                            HStack(spacing: 12) {
                                Text("\(Int(point.temp)) °C")
                                    .frame(width: 46, alignment: .leading)
                                    .monospacedDigit()
                                Slider(value: $point.speed, in: 0...100, step: 5)
                                    .onChange(of: point.speed) { _, _ in
                                        fanControl.sync(fans: fans, maxTemp: maxTemp)
                                    }
                                Text("\(Int(point.speed))%")
                                    .frame(width: 40, alignment: .trailing)
                                    .monospacedDigit()
                            }
                            .font(.system(size: 12))
                        }
                    }
                }
            }
            
            HStack {
                Button(L("Сбросить в Авто")) {
                    fanControl.controlMode = .auto
                    fanControl.sync(fans: fans, maxTemp: maxTemp, forceAutoReset: true)
                }
                .buttonStyle(.bordered)
                Spacer()
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 400)
        .background(.ultraThinMaterial)
    }
}
