import SwiftUI
import AppKit
import ServiceManagement

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general, monitoring, intelligence, hotkeys, security
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .general: return L10n.translate("Основные")
        case .monitoring: return L10n.translate("Мониторинг")
        case .intelligence: return L10n.translate("Интеллект")
        case .hotkeys: return L10n.translate("Сочетания клавиш")
        case .security: return L10n.translate("Конфиденциальность")
        }
    }
    
    var subtitle: String {
        switch self {
        case .general: return L10n.translate("Запуск, язык интерфейса, оформление и обновления.")
        case .monitoring: return L10n.translate("Интервал опроса датчиков, строка меню и автозапуск.")
        case .intelligence: return L10n.translate("Локальные языковые модели Colibri и управление памятью.")
        case .hotkeys: return L10n.translate("Глобальные горячие клавиши для быстрого доступа.")
        case .security: return L10n.translate("Gatekeeper, сертификаты подписи и AI-аудит сборки.")
        }
    }
    
    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .monitoring: return "gauge.with.dots.needle.67percent"
        case .intelligence: return "sparkles"
        case .hotkeys: return "command"
        case .security: return "hand.raised.fill"
        }
    }
    
    var tint: Color {
        switch self {
        case .general: return .blue
        case .monitoring: return .green
        case .intelligence: return .purple
        case .hotkeys: return .gray
        case .security: return .orange
        }
    }
    
    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        return title.lowercased().contains(q) || subtitle.lowercased().contains(q)
    }
}

struct SettingsView: View {
    @State private var selectedTab: SettingsTab = .general
    @State private var searchText: String = ""
    @State private var ai = LocalAIService.shared
    @State private var signingLogInput: String = ""
    @State private var signingAIAdvice: String?
    @State private var isAnalyzingSigning = false
    @EnvironmentObject private var monitor: MonitorStore
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("language") private var language = L10n.defaultLanguage
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("startMinimized") private var startMinimized = false
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true
    @StateObject private var updater = AppUpdateChecker.shared
    @StateObject private var hotkeys = HotkeyManager.shared
    @StateObject private var securityScanner = SecurityScanner.shared
    @AppStorage("macinfo_sec_show_dev_certs") private var showDevCerts = false
    @AppStorage("macinfo_sec_codesign_identity") private var codesignIdentity = "Ad-Hoc (-)"
    @AppStorage("macinfo_sec_notary_profile") private var notaryProfile = ""
    @AppStorage("menuMetrics") private var menuMetrics = MenuBarConfiguration.defaultEncoded
    @State private var launchAtLogin = false
    
    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }
    
    private var filteredTabs: [SettingsTab] {
        SettingsTab.allCases.filter { $0.matches(searchText) }
    }
    
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField(L10n.translate("Поиск"), text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(filteredTabs) { tab in
                            Button { selectedTab = tab } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.primary.opacity(selectedTab == tab ? 0.14 : 0.07))
                                            .frame(width: 22, height: 22)
                                        Image(systemName: tab.icon)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(selectedTab == tab ? .primary : .secondary)
                                    }
                                    Text(tab.title)
                                        .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selectedTab == tab ? Color.accentColor.opacity(0.22) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .padding(12)
            .frame(width: 235)
            .background(Color.primary.opacity(0.03))
            
            Divider().opacity(0.35)
            
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                                .frame(width: 40, height: 40)
                            Image(systemName: selectedTab.icon)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(selectedTab == .intelligence ? Color.purple : Color.blue)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(selectedTab.title)
                                .font(.system(size: 18, weight: .semibold))
                            Text(selectedTab.subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.bottom, 4)
                    
                    switch selectedTab {
                    case .general:
                        generalSettingsContent
                    case .monitoring:
                        monitoringSettingsContent
                    case .intelligence:
                        localAISection
                    case .hotkeys:
                        hotkeysSettingsContent
                    case .security:
                        securitySettingsContent
                    }
                }
                .padding(22)
            }
            .scrollIndicators(.hidden)
        }
        .id(language)
        .containerBackground(.ultraThinMaterial, for: .window)
        .frame(width: 780, height: 620)
        .background(WindowTitle(title: "\(L("Настройки")) — MacInfo"))
        .onChange(of: searchText) { _, _ in
            if let first = filteredTabs.first, !filteredTabs.contains(selectedTab) {
                selectedTab = first
            }
        }
        .onAppear {
            syncLaunchAtLoginState()
            if !showMenuBar { startMinimized = false }
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue != "main" && window.level == .normal {
                    window.isOpaque = false
                    window.backgroundColor = .clear
                    window.titlebarAppearsTransparent = true
                }
            }
        }
    }
    
    @ViewBuilder
    private var generalSettingsContent: some View {
        // Карточка с иконкой и версией
        settingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MacInfo")
                            .font(.system(size: 20, weight: .semibold))
                        Text(L("Версия \(AppInfo.version)"))
                            .font(.system(size: 11))
                            .foregroundStyle(.primary.opacity(0.45))
                    }
                    Spacer()
                    
                    Button {
                        updater.checkNow()
                    } label: {
                        HStack(spacing: 6) {
                            if case .checking = updater.state {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text(L("Проверить обновления"))
                        }
                    }
                    .controlSize(.small)
                    .disabled(updater.state == .checking)
                }
                
                UpdateStatusBanner(updater: updater)
            }
        }
        
        
        // Секция: Язык и оформление
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Язык и оформление"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.45))
                .padding(.leading, 8)
            
            settingsCard {
                VStack(spacing: 14) {
                    HStack {
                        Text(L("Язык приложения"))
                        Spacer()
                        Picker("", selection: $language) {
                            ForEach(AppLanguage.allCases) { item in
                                Text(item.nativeName).tag(item.rawValue)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    
                    HStack {
                        Text(L("Тема"))
                        Spacer()
                        Picker("", selection: $appearance) {
                            Text(L("Тёмная")).tag("dark")
                            Text(L("Светлая")).tag("light")
                            Text(L("Системная")).tag("system")
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
        }
        
        
    }
    
    @ViewBuilder
    private var monitoringSettingsContent: some View {
        // Секция: Мониторинг
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Мониторинг"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.45))
                .padding(.leading, 8)
            
            settingsCard {
                VStack(spacing: 14) {
                    HStack {
                        Text(L("Обновление показателей"))
                        Spacer()
                        Picker("", selection: $monitor.interval) {
                            Text(L("Каждую секунду")).tag(1.0)
                            Text(L("Каждые 2 секунды")).tag(2.0)
                            Text(L("Каждые 5 секунд")).tag(5.0)
                            Text(L("Каждые 10 секунд")).tag(10.0)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    
                    Toggle(L("Показывать строку меню"), isOn: $showMenuBar)
                        .onChange(of: showMenuBar) { _, isShown in
                            if !isShown { startMinimized = false }
                        }
                    
                    MenuMetricPicker(encoded: $menuMetrics)
                    
                    Toggle(L("Приостановить мониторинг"), isOn: $monitor.paused)
                    
                    Toggle(L("Запускать при входе в систему"), isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, enabled in
                            setLaunchAtLogin(enabled)
                        }
                    
                    Toggle(L("Запускать свёрнутым в строку меню"), isOn: $startMinimized)
                        .disabled(!showMenuBar)
                    
                    Toggle(L("Автоматически проверять обновления"), isOn: $autoCheckUpdates)
                }
                .toggleStyle(LeadingLabelSwitchStyle())
            }
        }
        
        
    }
    
    @ViewBuilder
    private var securitySettingsContent: some View {
        // Секция: Подпись и безопасность (SentineliTG)
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Подпись и безопасность"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.45))
                .padding(.horizontal, 8)
            
            settingsCard {
                VStack(spacing: 12) {
                    Toggle(L("Показывать сертификаты Apple Development"), isOn: $showDevCerts)
                        .toggleStyle(.switch)
                        .onChange(of: showDevCerts) { _, _ in
                            securityScanner.reloadIdentities()
                        }
                    
                    HStack {
                        Text(L("Сертификат подписи"))
                        Spacer()
                        Picker("", selection: $codesignIdentity) {
                            ForEach(securityScanner.availableIdentities, id: \.self) { id in
                                Text(id).tag(id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                        .onAppear { securityScanner.reloadIdentities() }
                    }
                    
                    HStack {
                        Text(L("Профиль нотаризации"))
                        Spacer()
                        TextField("notarytool profile", text: $notaryProfile)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                    }
                    
                    Divider()
                    
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gatekeeper")
                            Text(securityScanner.isGatekeeperEnabled ? L("Gatekeeper включён") : L("Gatekeeper отключён"))
                                .font(.caption)
                                .foregroundStyle(securityScanner.isGatekeeperEnabled ? Color.secondary : Color.orange)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { securityScanner.isGatekeeperEnabled },
                            set: { securityScanner.toggleGatekeeper(enable: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                    
                    Divider().opacity(0.3)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(L("AI-помощник подписи и нотаризации"), systemImage: "sparkles")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            if signingAIAdvice != nil {
                                Button(L("Очистить")) {
                                    signingAIAdvice = nil
                                    signingLogInput = ""
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            }
                        }
                        
                        TextField(L("Вставьте текст ошибки codesign / notarytool (или оставьте пустым для аудита)"), text: $signingLogInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                        
                        Button {
                            Task {
                                isAnalyzingSigning = true
                                defer { isAnalyzingSigning = false }
                                let context = "Сертификат: \(codesignIdentity), Профиль: \(notaryProfile), Gatekeeper: \(securityScanner.isGatekeeperEnabled), Лог: \(signingLogInput.isEmpty ? "Проверка настроек" : signingLogInput)"
                                let prompt = "Ты эксперт по macOS codesign и notarytool. Объясни ошибку или оцени настройки подписи кратко."
                                do {
                                    signingAIAdvice = try await ai.ask(systemPrompt: prompt, userContent: context)
                                } catch {
                                    signingAIAdvice = "Ошибка AI: \(error.localizedDescription)"
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if isAnalyzingSigning {
                                    ProgressView().controlSize(.mini)
                                    Text(L("Анализ…"))
                                } else {
                                    Image(systemName: "checkmark.shield")
                                    Text(signingLogInput.isEmpty ? L("Проверить конфигурацию подписи (AI)") : L("Расшифровать ошибку (AI)"))
                                }
                            }
                        }
                        .controlSize(.small)
                        .disabled(isAnalyzingSigning || ai.installedModels.isEmpty)
                        
                        if let advice = signingAIAdvice {
                            Text(LocalizedStringKey(advice))
                                .font(.system(size: 11))
                                .foregroundStyle(.primary.opacity(0.9))
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
        
        
    }
    
    @ViewBuilder
    private var hotkeysSettingsContent: some View {
        // Секция: Горячие клавиши
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Горячие клавиши"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.45))
                Spacer()
                Button(L("Сбросить")) {
                    hotkeys.resetDefaults()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            
            settingsCard {
                VStack(spacing: 12) {
                    ForEach(HotkeyAction.allCases) { action in
                        HStack {
                            Text(LocalizedStringKey(action.titleKey))
                            Spacer()
                            HotkeyRecorderButton(
                                combo: hotkeys.combo(for: action),
                                onChange: { newCombo in
                                    hotkeys.setCombo(newCombo, for: action)
                                }
                            )
                        }
                    }
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    
    private func syncLaunchAtLoginState() {
        let status = SMAppService.mainApp.status
        if status == .enabled || status == .requiresApproval {
            launchAtLogin = true
        } else {
            launchAtLogin = isLoginItemPresentViaAppleScript()
        }
    }
    
    private func setLaunchAtLogin(_ enabled: Bool) {
        let status = SMAppService.mainApp.status
        let isSMRegistered = (status == .enabled || status == .requiresApproval)
        
        do {
            if enabled {
                if !isSMRegistered {
                    try SMAppService.mainApp.register()
                }
            } else {
                if isSMRegistered {
                    try SMAppService.mainApp.unregister()
                }
                removeLoginItemViaAppleScript()
            }
        } catch {
            if enabled {
                addLoginItemViaAppleScript()
            } else {
                removeLoginItemViaAppleScript()
            }
        }
        syncLaunchAtLoginState()
    }
    
    private func isLoginItemPresentViaAppleScript() -> Bool {
        let script = "tell application \"System Events\" to get the name of every login item"
        guard let appleScript = NSAppleScript(source: script) else { return false }
        var error: NSDictionary?
        let result = appleScript.executeAndReturnError(&error)
        let count = result.numberOfItems
        guard count > 0 else { return false }
        for i in 1...count {
            if result.atIndex(i)?.stringValue == "MacInfo" {
                return true
            }
        }
        return false
    }
    
    private func addLoginItemViaAppleScript() {
        let appPath = Bundle.main.bundleURL.path
        let script = "tell application \"System Events\" to make login item at end with properties {name:\"MacInfo\", path:\"\(appPath)\", hidden:false}"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }
    
    private func removeLoginItemViaAppleScript() {
        let script = "tell application \"System Events\" to delete login item \"MacInfo\""
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }
    
    // MARK: - Локальный AI (Colibri)
    @ViewBuilder
    private var localAISection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Локальный AI (Colibri)"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.45))
                    .padding(.leading, 8)
                Spacer()
                
                HStack(spacing: 5) {
                    Circle()
                        .fill(aiStatusColor)
                        .frame(width: 6, height: 6)
                    Text("\(aiStatusText) • \(ai.totalRAMGB) GB RAM")
                        .font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.45))
                }
                .padding(.trailing, 8)
            }
            
            settingsCard {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(ai.catalog) { model in
                        aiModelRow(model)
                        
                        if model.id != ai.catalog.last?.id {
                            Divider().opacity(0.3)
                        }
                    }
                    
                    if case .failed(let err) = ai.status {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                        }
                    }
                    
                    Divider().opacity(0.3)
                    
                    HStack {
                        Button {
                            NSWorkspace.shared.open(ai.modelsFolder)
                        } label: {
                            Label(L("Папка моделей"), systemImage: "folder")
                        }
                        .controlSize(.small)
                        
                        Spacer()
                        
                        if ai.status == .ready || ai.status == .thinking || ai.status == .starting {
                            Button(role: .destructive) {
                                ai.stopEngine()
                            } label: {
                                Label(L("Выгрузить из памяти"), systemImage: "memorychip")
                            }
                            .controlSize(.small)
                        } else if ai.installedModels.contains(ai.selectedModelID) {
                            Button {
                                Task { try? await ai.startEngineIfNeeded() }
                            } label: {
                                Label(L("Запустить движок"), systemImage: "bolt.fill")
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            .id(language)
            
            Text(L("Вычисления выполняются локально на вашем Mac. Движок выгружается из RAM через 5 минут простоя."))
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.45))
                .padding(.horizontal, 8)
        }
    }
    
    @ViewBuilder
    private func aiModelRow(_ model: ColibriModelOption) -> some View {
        let isInstalled = ai.installedModels.contains(model.id)
        let isSelected = ai.selectedModelID == model.id
        let isEnoughRAM = ai.totalRAMGB >= model.minRAMGB
        
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: isSelected && isInstalled ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected && isInstalled ? Color.accentColor : .primary.opacity(0.3))
                
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.localizedTitle)
                            .font(.system(size: 13, weight: .medium))
                        
                        Text("\(String(format: "%.1f", model.sizeGB)) GB")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        
                        if !isEnoughRAM {
                            Text(L("Мало RAM"))
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    
                    Text(model.localizedSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.45))
                }
                
                Spacer()
                
                if case .downloading(let progress) = ai.status, ai.selectedModelID == model.id {
                    HStack(spacing: 6) {
                        Text("\(Int(progress * 100))%")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                        
                        Button {
                            ai.cancelDownload()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                } else if isInstalled {
                    Button(role: .destructive) {
                        ai.removeModel(model)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .controlSize(.small)
                } else {
                    Button {
                        ai.startDownload(model)
                    } label: {
                        Label(L("Скачать"), systemImage: "arrow.down.circle")
                    }
                    .controlSize(.small)
                }
            }
            
            if case .downloading(let progress) = ai.status, ai.selectedModelID == model.id {
                ProgressView(value: progress, total: 1.0)
                    .progressViewStyle(.linear)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isInstalled && ai.selectedModelID != model.id {
                ai.stopEngine()
                ai.selectedModelID = model.id
            }
        }
    }
    
    private var aiStatusColor: Color {
        switch ai.status {
        case .ready: return .green
        case .starting, .thinking, .downloading: return .blue
        case .failed: return .red
        case .idle: return .gray
        }
    }
    
    private var aiStatusText: String {
        switch ai.status {
        case .idle: return L("Выгружен")
        case .downloading: return L("Загрузка")
        case .starting: return L("Запуск")
        case .ready: return L("Активен")
        case .thinking: return L("Думает")
        case .failed: return L("Ошибка")
        }
    }
    
    struct MenuMonitorView: View {
        @StateObject private var fanControl = FanControlStore.shared
        @EnvironmentObject private var monitor: MonitorStore
        @Environment(\.openWindow) private var openWindow
        @AppStorage("monitorPanels") private var encoded = MonitorConfiguration.defaultEncoded
        @AppStorage("menuMetrics") private var menuMetrics = MenuBarConfiguration.defaultEncoded
        @State private var contentHeight: CGFloat = 300
        
        private var appIcon: NSImage {
            NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
        }
        
        private var orderedPanels: [MonitorPanel] {
            MonitorConfiguration(encoded: encoded).ordered(prioritizing: menuMetrics)
        }
        
        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                    Text("MacInfo")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button { monitor.paused.toggle() } label: {
                        Image(systemName: monitor.paused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(.plain)
                    .help(L("Приостановить или продолжить мониторинг"))
                }
                
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(orderedPanels) {
                            MonitorPanelView(panel: $0)
                        }
                    }
                    .id(menuMetrics)
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { contentHeight = geo.size.height }
                                .onChange(of: geo.size.height) { _, newHeight in
                                    contentHeight = newHeight
                                }
                        }
                    )
                }
                .frame(height: min(max(contentHeight, 100), 385))
                
                if !monitor.snapshot.fans.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(L("Охлаждение"), systemImage: "fanblades")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let fan = monitor.snapshot.fans.first {
                                Text("\(Int(fan.current)) RPM")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(.primary.opacity(0.45))
                                    .monospacedDigit()
                            }
                        }
                        
                        HStack(spacing: 6) {
                            menuCoolingButton(
                                title: L("Авто"),
                                isActive: fanControl.controlMode == .auto
                            ) {
                                fanControl.activePreset = nil
                                fanControl.controlMode = .auto
                                let temp = monitor.snapshot.cpuTemperature ?? 45.0
                                fanControl.sync(fans: monitor.snapshot.fans, maxTemp: temp, forceAutoReset: true)
                            }
                            
                            ForEach(FanCurvePreset.allCases) { preset in
                                menuCoolingButton(
                                    title: preset.title,
                                    isActive: fanControl.controlMode == .curve && fanControl.activePreset == preset
                                ) {
                                    let temp = monitor.snapshot.cpuTemperature ?? 45.0
                                    fanControl.applyPreset(preset, fans: monitor.snapshot.fans, maxTemp: temp)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                
                HStack {
                    Button(L("Открыть MacInfo")) {
                        AppDelegate.closeMenuBarExtra()
                        NSApp.setActivationPolicy(.regular)
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    Spacer()
                    Button { NSApp.terminate(nil) } label: {
                        Image(systemName: "power")
                    }
                    .help(L("Завершить MacInfo"))
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
            .padding(14)
            .frame(width: 350)
            .frame(minHeight: 550, idealHeight: 600)
            .task { monitor.start() }
        }
        
        private func menuCoolingButton(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        isActive ? Palette.blue.opacity(0.22) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .foregroundStyle(isActive ? Palette.blue : .primary)
            }
            .buttonStyle(.plain)
        }
    }
    
    private struct LeadingLabelSwitchStyle: ToggleStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack {
                configuration.label
                Spacer()
                Toggle("", isOn: configuration.$isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }
}

struct UpdateStatusBanner: View {
    @ObservedObject var updater: AppUpdateChecker
    
    var body: some View {
        switch updater.state {
        case .idle, .checking:
            EmptyView()
        case .upToDate:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(L("Установлена последняя версия"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        case let .updateAvailable(version, downloadURL, pageURL):
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.green)
                Text(String(format: L("Доступна новая версия %@"), version))
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button(L("Скачать .dmg")) {
                    NSWorkspace.shared.open(downloadURL)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                
                Button(L("Релиз")) {
                    NSWorkspace.shared.open(pageURL)
                }
                .controlSize(.small)
            }
        case .failed:
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(L("Не удалось проверить обновления"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }
}


struct HotkeyRecorderButton: View {
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void
    @State private var isRecording = false
    @State private var monitor: Any?
    
    var body: some View {
        HStack(spacing: 6) {
            Button {
                if isRecording {
                    stopCapture()
                } else {
                    startCapture()
                }
            } label: {
                Text(isRecording ? L("Нажмите клавиши…") : (combo?.displayString ?? L("Не назначено")))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isRecording ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            
            if combo != nil && !isRecording {
                Button {
                    onChange(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .onDisappear { stopCapture() }
    }
    
    private func startCapture() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape отменяет
                stopCapture()
                return nil
            }
            let mods = KeyCombo.carbonModifiers(from: event.modifierFlags)
            guard mods != 0 else { return nil }
            let newCombo = KeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods)
            onChange(newCombo)
            stopCapture()
            return nil
        }
    }
    
    private func stopCapture() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }
}
