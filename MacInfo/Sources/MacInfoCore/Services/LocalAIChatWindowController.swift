import AppKit
import SwiftUI

public struct LocalAIChatMessage: Identifiable, Equatable {
    public let id = UUID()
    public let role: Role
    public let text: String
    public let hasMetricsContext: Bool
    public let timestamp = Date()
    public enum Role { case user, assistant, systemError }
}

public extension Notification.Name {
    static let localAIChatAttachMetrics = Notification.Name("localAIChatAttachMetrics")
}

@MainActor
public final class LocalAIChatWindowController {
    public static let shared = LocalAIChatWindowController()
    private var window: NSWindow?
    public var metricsProvider: (() -> String)?
    private init() {}

    public func show(attachMetrics: Bool = false) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if attachMetrics { NotificationCenter.default.post(name: .localAIChatAttachMetrics, object: nil) }
            return
        }
        let hosting = NSHostingController(rootView: LocalAIChatView(initialAttachMetrics: attachMetrics))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        win.title = L("Чат с Colibri AI")
        win.minSize = NSSize(width: 400, height: 460)
        win.isOpaque = true
        win.backgroundColor = .windowBackgroundColor
        win.titlebarAppearsTransparent = false
        win.toolbar = NSToolbar()
        win.toolbarStyle = .unifiedCompact
        win.contentViewController = hosting
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }
}

struct LocalAIChatView: View {
    @State private var ai = LocalAIService.shared
    @State private var messages: [LocalAIChatMessage] = []
    @State private var inputText: String = ""
    @State private var attachMacMetrics: Bool
    @State private var isSending = false

    init(initialAttachMetrics: Bool = false) { _attachMacMetrics = State(initialValue: initialAttachMetrics) }

    private var installedCatalog: [ColibriModelOption] {
        ai.catalog.filter { ai.installedModels.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(statusColor).frame(width: 9, height: 9)
                if installedCatalog.count > 1 {
                    Picker("", selection: $ai.selectedModelID) {
                        ForEach(installedCatalog) { m in Text(LocalizedStringKey(m.title)).tag(m.id) }
                    }.labelsHidden().frame(maxWidth: 240).disabled(isSending)
                } else {
                    Text(LocalizedStringKey(installedCatalog.first?.title ?? ai.selectedModelID)).font(.subheadline.weight(.semibold))
                }
                Text(statusSubtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if !messages.isEmpty {
                    Button { messages.removeAll() } label: { Image(systemName: "trash") }
                        .buttonStyle(.bordered).controlSize(.small).disabled(isSending).help(L("Очистить чат"))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10).background(Color(nsColor: .windowBackgroundColor))
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty { emptyStateView } else {
                            ForEach(messages) { msg in messageBubble(msg).id(msg.id) }
                        }
                        if isSending {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(ai.status == .starting ? L("Запуск модели…") : L("Colibri думает…")).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .id("typing_indicator")
                        }
                    }.padding(16)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
                .onChange(of: messages.count) { _, _ in if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
                .onChange(of: isSending) { _, s in if s { withAnimation { proxy.scrollTo("typing_indicator", anchor: .bottom) } } }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $attachMacMetrics) {
                    HStack(spacing: 5) {
                        Image(systemName: "cpu").foregroundStyle(attachMacMetrics ? Color.accentColor : .secondary)
                        Text(L("Добавить метрики Mac в контекст")).font(.caption)
                    }
                }.toggleStyle(.checkbox)
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(L("Напишите сообщение…"), text: $inputText, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...4)
                        .onSubmit { if !NSEvent.modifierFlags.contains(.shift) { sendMessage() } }
                        .disabled(isSending || ai.installedModels.isEmpty)
                    Button { sendMessage() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 24)) }
                        .buttonStyle(.plain).foregroundStyle(canSend ? Color.accentColor : .secondary).disabled(!canSend)
                }
            }.padding(12).background(Color(nsColor: .windowBackgroundColor))
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: .localAIChatAttachMetrics)) { _ in attachMacMetrics = true }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "bubble.left.and.text.bubble.right.fill").font(.system(size: 32)).foregroundStyle(Color.accentColor.opacity(0.85))
            Text(L("Локальный AI-ассистент MacInfo")).font(.headline)
            Text(L("Задайте вопрос или прикрепите текущие метрики Mac для диагностики."))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 28)
            VStack(spacing: 6) {
                quickPromptChip(L("Проверь состояние и температуру Mac"), withMetrics: true)
                quickPromptChip(L("Какие процессы сильнее всего нагружают систему?"), withMetrics: true)
            }.padding(.top, 6)
        }.frame(maxWidth: .infinity).padding(.top, 56)
    }

    private func quickPromptChip(_ title: String, withMetrics: Bool) -> some View {
        Button {
            attachMacMetrics = withMetrics
            inputText = title
            sendMessage()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.caption2)
                Text(title).font(.caption)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }.buttonStyle(.plain).disabled(isSending || ai.installedModels.isEmpty)
    }

    private var canSend: Bool { !isSending && !ai.installedModels.isEmpty && !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var statusColor: Color { ai.installedModels.isEmpty ? .orange : (ai.status == .ready ? .green : (ai.status == .idle ? .secondary : .blue)) }
    private var statusSubtitle: String {
        if ai.installedModels.isEmpty { return L("Модель не установлена (скачайте в Настройках)") }
        switch ai.status {
        case .ready: return L("Готов в памяти")
        case .starting: return L("Загрузка в RAM…")
        case .thinking: return L("Генерация ответа…")
        default: return L("Ожидает запроса")
        }
    }

    @ViewBuilder
    private func messageBubble(_ msg: LocalAIChatMessage) -> some View {
        HStack(alignment: .top) {
            if msg.role == .user { Spacer(minLength: 44) }
            VStack(alignment: msg.role == .user ? .trailing : .leading, spacing: 4) {
                if msg.hasMetricsContext { Label(L("С метриками Mac"), systemImage: "cpu").font(.caption2).foregroundStyle(.secondary) }
                Text(LocalizedStringKey(cleanMarkdownBullets(msg.text)))
                    .font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(msg.role == .user ? Color.accentColor : (msg.role == .systemError ? Color.red.opacity(0.15) : Color(nsColor: .controlBackgroundColor)))
                    .foregroundStyle(msg.role == .user ? .white : .primary)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(msg.role == .user ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1))
                if msg.role == .assistant {
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(msg.text, forType: .string) } label: {
                        Label(L("Копировать"), systemImage: "doc.on.doc").font(.caption2).foregroundStyle(.secondary)
                    }.buttonStyle(.plain).padding(.leading, 4)
                }
            }
            if msg.role != .user { Spacer(minLength: 44) }
        }
    }

    private func cleanMarkdownBullets(_ raw: String) -> String {
        raw.replacingOccurrences(of: "(?m)^\\s*\\*\\s+", with: "• ", options: .regularExpression)
    }

    private func sendMessage() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        let includeMetrics = attachMacMetrics
        let metricsSnapshot = includeMetrics ? (LocalAIChatWindowController.shared.metricsProvider?() ?? "") : ""
        messages.append(LocalAIChatMessage(role: .user, text: trimmed, hasMetricsContext: includeMetrics && !metricsSnapshot.isEmpty))
        inputText = ""
        isSending = true
        var promptBody = messages.suffix(6).map { "\($0.role == .user ? "User" : "Assistant"): \($0.text)" }.joined(separator: "\n")
        if includeMetrics && !metricsSnapshot.isEmpty { promptBody += "\n\n[Current Mac Telemetry]: \(metricsSnapshot)" }
        if let verifiedCalc = NumlexCalculatorService.shared.verifiedContextForPrompt(trimmed) {
            promptBody += "\n\n[Verified NumlexCore Exact Calculation]: \(verifiedCalc)\nUse this exact verified value in your answer."
        }
        Task { @MainActor in
            defer { isSending = false }
            do {
                let reply = try await ai.ask(systemPrompt: "You are Colibri, a helpful local AI assistant built into MacInfo for macOS.", userContent: promptBody)
                messages.append(LocalAIChatMessage(role: .assistant, text: reply, hasMetricsContext: false))
            } catch {
                messages.append(LocalAIChatMessage(role: .systemError, text: "\(L("Ошибка AI")): \(error.localizedDescription)", hasMetricsContext: false))
            }
        }
    }
}
