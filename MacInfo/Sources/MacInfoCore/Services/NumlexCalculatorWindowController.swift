import AppKit
import Combine
import SwiftUI
import NumlexCore

private final class NumlexMainCalculatorWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers.contains(.command), (event.keyCode == 12 || key == "q" || key == "й") {
            return true
        }
        if modifiers == [.command], key == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
public final class NumlexCalculatorWindowController: NSObject, NSWindowDelegate {
    public static let shared = NumlexCalculatorWindowController()
    private var window: NSWindow?
    private var keyMonitor: Any?

    private override init() {
        super.init()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if mods.contains(.command), (event.keyCode == 12 || ch == "q" || ch == "й") {
                if NSApp.keyWindow is NumlexMainCalculatorWindow || self?.window?.isVisible == true {
                    return nil
                }
            }
            return event
        }
    }

    public func show(initialText: String? = nil) {
        if let existing = window {
            if let text = initialText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NumlexNotebookStore.shared.appendOrSet(text)
            }
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        
        if let text = initialText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            NumlexNotebookStore.shared.appendOrSet(text)
        }
        
        let contentView = NumlexNotebookCalculatorView()
        let hosting = NSHostingController(rootView: contentView)
        
        let win = NumlexMainCalculatorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L("Калькулятор Numlex")
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.minSize = NSSize(width: 520, height: 300)
        win.center()
        win.contentViewController = hosting
        win.delegate = self
        win.isReleasedWhenClosed = false
        
        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
    
    public func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

@MainActor
final class NumlexNotebookStore: ObservableObject {
    static let shared = NumlexNotebookStore()
    private static let storageKey = "MacInfo.NumlexNotebookText.v1"
    
    @Published var text: String {
        didSet {
            UserDefaults.standard.set(text, forKey: Self.storageKey)
        }
    }
    
    private init() {
        self.text = UserDefaults.standard.string(forKey: Self.storageKey) ?? "125 * 5\n"
    }
    
    func appendOrSet(_ snippet: String) {
        let trimmed = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = trimmed + "\n"
        } else if !text.contains(trimmed) {
            if !text.hasSuffix("\n") { text += "\n" }
            text += trimmed + "\n"
        }
    }
}

struct EvaluatedNotebookRow: Identifiable {
    let id: Int
    let lineNumber: Int
    let sourceText: String
    let answerText: String
    let isTotalRow: Bool
}

struct NumlexNotebookCalculatorView: View {
    @ObservedObject private var store = NumlexNotebookStore.shared
    @ObservedObject private var calcService = NumlexCalculatorService.shared
    @State private var copiedRowID: Int? = nil
    @State private var copiedTotal: Bool = false
    
    private var evaluation: (rows: [EvaluatedNotebookRow], totalText: String?) {
        let rawLines = store.text.components(separatedBy: "\n")
        var vars: [String: Double] = [:]
        let sheetLines = evaluateSheet(
            store.text,
            variables: &vars,
            rates: calcService.rates,
            decimalPlaces: 4
        )
        
        var byIndex: [Int: SheetLine] = [:]
        for sl in sheetLines {
            byIndex[sl.sourceLineIndex] = sl
        }
        
        var out: [EvaluatedNotebookRow] = []
        for (idx, lineStr) in rawLines.enumerated() {
            let trimmed = lineStr.trimmingCharacters(in: .whitespaces)
            var ans = ""
            var isTotal = false
            if let sl = byIndex[idx] {
                isTotal = sl.isTotal
                switch sl.result {
                case .blank, .skip, .title, .brokenToken, .error:
                    ans = ""
                case .money(let v, let currency):
                    ans = "\(formatDisplayValue(v, decimalPlaces: 2)) \(currency)"
                case .number(let v, _, _, _), .variable(_, let v, _, _):
                    if let quick = calcService.evaluate(trimmed), quick != trimmed {
                        ans = quick
                    } else {
                        ans = formatDisplayValue(v, decimalPlaces: 4)
                    }
                default:
                    if let quick = calcService.evaluate(trimmed), quick != trimmed {
                        ans = quick
                    }
                }
            } else if !trimmed.isEmpty, let quick = calcService.evaluate(trimmed), quick != trimmed {
                ans = quick
            }
            out.append(EvaluatedNotebookRow(
                id: idx,
                lineNumber: idx + 1,
                sourceText: lineStr,
                answerText: ans,
                isTotalRow: isTotal
            ))
        }

        let totalStr: String? = {
            if let agg = SheetFooterTotal.aggregate(sheetLines) {
                return formatDisplayValue(agg, decimalPlaces: 4)
            }
            return nil
        }()
        
        return (out, totalStr)
    }
    
    var body: some View {
        let eval = evaluation
        VStack(spacing: 0) {
            // Верхняя панель инструментов
            HStack(spacing: 10) {
                Spacer().frame(width: 68) // место под светофор окна
                
                Label(L("Калькулятор Numlex"), systemImage: "function")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                Button {
                    let allAnswers = eval.rows
                        .filter { !$0.answerText.isEmpty }
                        .map { "\($0.sourceText.trimmingCharacters(in: .whitespaces)) = \($0.answerText)" }
                        .joined(separator: "\n")
                    if !allAnswers.isEmpty {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(allAnswers, forType: .string)
                    }
                } label: {
                    Label(L("Копировать всё"), systemImage: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                
                Button {
                    store.text = ""
                } label: {
                    Label(L("Очистить"), systemImage: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
            
            Divider()
            
            // Основная рабочая область: слева редактор с номерами строк, справа колонка ответов
            GeometryReader { geo in
                let answerWidth = max(180, min(250, geo.size.width * 0.34))
                HStack(spacing: 0) {
                    // Левая колонка: номера строк + многострочный редактор
                    ZStack(alignment: .topLeading) {
                        // Номера строк
                        VStack(alignment: .trailing, spacing: 0) {
                            ForEach(eval.rows) { row in
                                Text("\(row.lineNumber)")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 28, height: 24, alignment: .trailing)
                            }
                            Spacer()
                        }
                        .padding(.top, 12)
                        .padding(.leading, 10)
                        
                        TextEditor(text: $store.text)
                            .font(.system(size: 16, weight: .medium, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(.leading, 44)
                            .padding(.top, 10)
                            .padding(.trailing, 10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.65))
                    
                    Divider()
                    
                    // Правая колонка: живые ответы + плашка Сумма внизу
                    ZStack(alignment: .bottom) {
                        ScrollView {
                            VStack(alignment: .trailing, spacing: 0) {
                                ForEach(eval.rows) { row in
                                    HStack {
                                        Spacer()
                                        if !row.answerText.isEmpty {
                                            Button {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(row.answerText, forType: .string)
                                                copiedRowID = row.id
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                                                    if copiedRowID == row.id { copiedRowID = nil }
                                                }
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Text(row.answerText)
                                                        .font(.system(size: 16, weight: row.isTotalRow ? .bold : .semibold, design: .monospaced))
                                                        .foregroundStyle(copiedRowID == row.id ? .green : .primary)
                                                    if copiedRowID == row.id {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 11, weight: .bold))
                                                            .foregroundStyle(.green)
                                                    }
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .help(L("Нажмите, чтобы скопировать результат"))
                                        }
                                    }
                                    .frame(height: 24)
                                    .padding(.horizontal, 16)
                                }
                            }
                            .padding(.top, 12)
                            .padding(.bottom, 58)
                        }
                        // Плашка "Сумма" внизу справа (как в Numlex)
                        if let total = eval.totalText {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(total, forType: .string)
                                copiedTotal = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedTotal = false }
                            } label: {
                                HStack {
                                    Text(L("Сумма"))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(total)
                                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                                        .foregroundStyle(copiedTotal ? .green : .primary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 12)
                            .help(L("Нажмите, чтобы скопировать сумму"))
                        }
                    }
                    .frame(width: answerWidth)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
                }
            }
        }
    }
}
