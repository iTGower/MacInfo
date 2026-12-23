import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

public enum WindowifyFrameMode: String, CaseIterable, Identifiable {
    case `default`
    case noTitlebar
    case transparentTitlebar
    
    public var id: Self { self }
    
    public var labelKey: String {
        switch self {
        case .default: return "Стандартные параметры с заголовком"
        case .noTitlebar: return "Расширенное изображение без заголовка"
        case .transparentTitlebar: return "Расширенное изображение с прозрачным заголовком"
        }
    }
}

struct WindowifyFrameAttributes {
    var closable = true
    var miniaturizable = true
    var resizable = true
    var fullSizeContentView = false
    var titlebarAppearsTransparent = false
    
    static func from(mode: WindowifyFrameMode) -> WindowifyFrameAttributes {
        var attrs = WindowifyFrameAttributes()
        switch mode {
        case .default:
            break
        case .noTitlebar:
            attrs.closable = false
            attrs.miniaturizable = false
            attrs.resizable = false
            attrs.titlebarAppearsTransparent = true
            attrs.fullSizeContentView = true
        case .transparentTitlebar:
            attrs.titlebarAppearsTransparent = true
            attrs.fullSizeContentView = true
        }
        return attrs
    }
}

private final class WindowifyPreviewWindow: NSWindow {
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

private final class WindowifyMainEditorWindow: NSWindow {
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
public final class WindowifyWindowController: NSObject, NSWindowDelegate {
    public static let shared = WindowifyWindowController()
    private var editorWindow: NSWindow?
    private var keyMonitor: Any?
    let sharedModel = WindowifyEditorModel()

    private override init() {
        super.init()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if mods.contains(.command), (event.keyCode == 12 || ch == "q" || ch == "й") {
                if let keyWin = NSApp.keyWindow,
                   keyWin is WindowifyMainEditorWindow || keyWin is WindowifyPreviewWindow {
                    return nil
                }
                if self?.editorWindow?.isVisible == true {
                    return nil
                }
            }
            return event
        }
    }

    public func show() {
        if let existing = editorWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        
        let hosting = NSHostingController(rootView: WindowifyEditorView(model: sharedModel))
        let win = WindowifyMainEditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = L("Оформление скриншотов (Windowify)")
        win.minSize = NSSize(width: 720, height: 420)
        win.center()
        win.contentViewController = hosting
        win.delegate = self
        win.isReleasedWhenClosed = false
        
        self.editorWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
    
    func hideTemporarily() {
        editorWindow?.orderOut(nil)
    }

    func restoreAfterCapture() {
        NSApp.activate(ignoringOtherApps: true)
        editorWindow?.makeKeyAndOrderFront(nil)
    }

    public func captureSelectionImmediately() {
        sharedModel.captureSilentlyAndPresent(arguments: ["-i", "-c"])
    }

    public func captureWindowImmediately() {
        sharedModel.captureSilentlyAndPresent(arguments: ["-i", "-w", "-c"])
    }

    public func windowWillClose(_ notification: Notification) {
        editorWindow = nil
    }
}

@MainActor
final class WindowifyEditorModel: ObservableObject {
    @Published var image: NSImage? {
        didSet { updatePreviewWindow() }
    }
    @Published var imageURL: URL?
    @Published var title: String = ""
    @Published var selectedMode: WindowifyFrameMode = .default {
        didSet {
            attributes = WindowifyFrameAttributes.from(mode: selectedMode)
            if image != nil { updatePreviewWindow() }
        }
    }
    @Published var statusBadge: String? = nil
    
    private(set) var attributes = WindowifyFrameAttributes()
    private static let fileTimestampFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        return fmt
    }()

    private var previewWindow: NSWindow?
    private var previewImageView: NSImageView?
    
    var canRefreshPreview: Bool { image != nil }
    
    func openImagePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg]
        
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadImage(from: url)
    }
    
    func pasteFromClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            loadImage(from: first)
            return
        }
        if let img = NSImage(pasteboard: pb), img.size.width > 0, img.size.height > 0 {
            imageURL = nil
            self.image = img
            flashStatus(L("Вставлено из буфера"))
        }
    }
    
    private func runScreenCapture(arguments: [String]) {
        let pb = NSPasteboard.general
        let prevCount = pb.changeCount
        WindowifyWindowController.shared.hideTemporarily()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = arguments
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try task.run()
                task.waitUntilExit()
                DispatchQueue.main.async {
                    WindowifyWindowController.shared.restoreAfterCapture()
                    guard let self else { return }
                    if NSPasteboard.general.changeCount != prevCount,
                       let img = NSImage(pasteboard: NSPasteboard.general),
                       img.size.width > 0 {
                        self.imageURL = nil
                        self.image = img
                        self.flashStatus(L("Снимок экрана загружен"))
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    WindowifyWindowController.shared.restoreAfterCapture()
                }
            }
        }
    }

    func captureSilentlyAndPresent(arguments: [String]) {
        let pb = NSPasteboard.general
        let prevCount = pb.changeCount
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = arguments
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try task.run()
                task.waitUntilExit()
                DispatchQueue.main.async {
                    guard let self else { return }
                    if NSPasteboard.general.changeCount != prevCount,
                       let img = NSImage(pasteboard: NSPasteboard.general),
                       img.size.width > 0 {
                        WindowifyWindowController.shared.show()
                        self.imageURL = nil
                        self.image = img
                        self.flashStatus(L("Снимок экрана загружен"))
                    }
                }
            } catch {}
        }
    }

    func cancelAndClear() {
        previewWindow?.orderOut(nil)
        self.image = nil
        self.imageURL = nil
        self.title = ""
        self.statusBadge = nil
    }

    func captureSelection(delaySeconds: Int = 2) {
        let args = delaySeconds > 0 ? ["-T", "\(delaySeconds)", "-i", "-c"] : ["-i", "-c"]
        runScreenCapture(arguments: args)
    }

    func captureWindow(delaySeconds: Int = 2) {
        let args = delaySeconds > 0 ? ["-T", "\(delaySeconds)", "-i", "-w", "-c"] : ["-i", "-w", "-c"]
        runScreenCapture(arguments: args)
    }

    func loadImage(from url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ["png", "jpg", "jpeg"].contains(ext),
              let loaded = NSImage(contentsOf: url),
              loaded.size.width > 0, loaded.size.height > 0 else { return }
        imageURL = url
        if title.isEmpty {
            title = url.deletingPathExtension().lastPathComponent
        }
        self.image = loaded
    }
    
    private func styleMask() -> NSWindow.StyleMask {
        var style: NSWindow.StyleMask = [.titled]
        if attributes.closable { style.insert(.closable) }
        if attributes.miniaturizable { style.insert(.miniaturizable) }
        if attributes.resizable { style.insert(.resizable) }
        if attributes.fullSizeContentView { style.insert(.fullSizeContentView) }
        return style
    }
    
    func updatePreviewWindow() {
        guard let image else {
            previewWindow?.orderOut(nil)
            return
        }
        
        if previewWindow == nil {
            let iv = NSImageView(frame: NSRect(origin: .zero, size: image.size))
            iv.imageScaling = .scaleAxesIndependently
            
            let win = WindowifyPreviewWindow(
                contentRect: NSRect(origin: .zero, size: image.size),
                styleMask: styleMask(),
                backing: .buffered,
                defer: false
            )
            win.isReleasedWhenClosed = false
            win.contentView = iv
            win.center()
            previewWindow = win
            previewImageView = iv
        }
        
        guard let previewWindow else { return }
        previewWindow.styleMask = styleMask()
        previewWindow.title = title
        previewImageView?.frame = NSRect(origin: .zero, size: image.size)
        previewImageView?.image = image
        previewWindow.setContentSize(image.size)
        previewWindow.titlebarAppearsTransparent = attributes.titlebarAppearsTransparent
        previewWindow.makeKeyAndOrderFront(nil)
    }
    
    /// Рендерит оформленный скриншот с рамкой macOS-окна (кнопки светофора, заголовок, тень) в PNG
    func renderFramedImage() -> NSImage? {
        guard let image else { return nil }
        let view = WindowifyRenderedFrameView(image: image, title: title, mode: selectedMode)
        let renderer = ImageRenderer(content: view)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0
        return renderer.nsImage
    }
    
    func copyFramedPNG() {
        guard let rendered = renderFramedImage() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([rendered])
        flashStatus(L("Готовый PNG скопирован"))
    }
    
    func saveFramedPNG() {
        guard let rendered = renderFramedImage(),
              let tiff = rendered.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else { return }
        
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let baseName: String = {
            if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return title.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let existing = imageURL?.deletingPathExtension().lastPathComponent {
                return existing
            }
            return "Windowify-\(Self.fileTimestampFormatter.string(from: Date()))"
        }()
        panel.nameFieldStringValue = "\(baseName)-framed.png"
        
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        try? pngData.write(to: dest)
        previewWindow?.orderOut(nil)
        self.image = nil
        self.imageURL = nil
        self.title = ""
        flashStatus(L("PNG сохранён"))
    }
    
    private func flashStatus(_ text: String) {
        statusBadge = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            if self?.statusBadge == text { self?.statusBadge = nil }
        }
    }
}

/// Чистый векторный рендер macOS-рамки окна для мгновенного экспорта и копирования PNG
private struct WindowifyRenderedFrameView: View {
    let image: NSImage
    let title: String
    let mode: WindowifyFrameMode
    
    private let titlebarHeight: CGFloat = 34
    private let cornerRadius: CGFloat = 12
    private let outerPadding: CGFloat = 28
    
    var body: some View {
        let w = min(image.size.width, 2400)
        let scale = w / max(image.size.width, 1)
        let h = image.size.height * scale
        
        ZStack {
            VStack(spacing: 0) {
                if mode == .default {
                    HStack(spacing: 8) {
                        trafficLights
                        Spacer()
                        if !title.isEmpty {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.primary.opacity(0.85))
                                .lineLimit(1)
                        }
                        Spacer()
                        Color.clear.frame(width: 52, height: 12)
                    }
                    .padding(.horizontal, 14)
                    .frame(width: w, height: titlebarHeight)
                    .background(Color(nsColor: .windowBackgroundColor))
                    Divider().frame(width: w)
                }
                ZStack(alignment: .topLeading) {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: w, height: h)
                    if mode == .transparentTitlebar {
                        HStack(spacing: 8) {
                            trafficLights
                            Spacer()
                            if !title.isEmpty {
                                Text(title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Color.clear.frame(width: 52, height: 12)
                        }
                        .padding(.horizontal, 14)
                        .frame(width: w, height: titlebarHeight)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.32), radius: 18, x: 0, y: 10)
        }
        .padding(outerPadding)
    }
    private var trafficLights: some View {
        HStack(spacing: 8) {
            Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
            Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
            Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 12, height: 12)
        }
    }
}
private struct WindowifyEditorView: View {
    @ObservedObject var model: WindowifyEditorModel
    @State private var isDropTarget = false
    var body: some View {
        HStack(spacing: 0) {
            // Левая панель настроек (как в Windowify + кнопки вставки/захвата/экспорта)
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Заголовок окна"))
                    .font(.headline)
                TextField(LocalizedStringKey("Заголовок окна"), text: $model.title)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    Button(L("Обновить предпросмотр")) {
                        model.updatePreviewWindow()
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(!model.canRefreshPreview)

                    Button(role: .destructive) {
                        model.cancelAndClear()
                    } label: {
                        Label(L("Отменить"), systemImage: "xmark.circle")
                    }
                    .keyboardShortcut(.escape, modifiers: [])
                    .disabled(!model.canRefreshPreview)
                    .help(L("Отменить и очистить текущий снимок (Esc)"))
                }

                Divider()

                Text(L("Стиль окна"))
                    .font(.headline)

                Picker(LocalizedStringKey("Стиль окна"), selection: $model.selectedMode) {
                    ForEach(WindowifyFrameMode.allCases) { mode in
                        Text(LocalizedStringKey(mode.labelKey)).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        Button {
                            model.openImagePanel()
                        } label: {
                            Label(L("Открыть…"), systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut("o", modifiers: .command)
                        .help(L("Открыть файл изображения (⌘O)"))

                        Button {
                            model.pasteFromClipboard()
                        } label: {
                            Label(L("Вставить"), systemImage: "doc.on.clipboard")
                                .frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut("v", modifiers: .command)
                        .help(L("Вставить изображение из буфера обмена (⌘V)"))

                        Button {
                            model.captureSelection()
                        } label: {
                            Label(L("Снимок области"), systemImage: "viewfinder")
                                .frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut("1", modifiers: [.command, .shift])
                        .help(L("Сделать снимок выбранной области экрана (⌘⇧1)"))

                        Button {
                            model.captureWindow()
                        } label: {
                            Label(L("Снимок окна"), systemImage: "macwindow")
                                .frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut("2", modifiers: [.command, .shift])
                        .help(L("Сделать снимок выбранного окна (⌘⇧2)"))

                        Button {
                            model.saveFramedPNG()
                        } label: {
                            Label(L("Сохранить PNG…"), systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canRefreshPreview)
                        .help(L("Сохранить оформленный PNG-файл (⌘S)"))

                        Button {
                            model.copyFramedPNG()
                        } label: {
                            Label(L("Копировать PNG"), systemImage: "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .disabled(!model.canRefreshPreview)
                        .help(L("Скопировать оформленный PNG в буфер обмена (⌘⇧C)"))
                    }

                    if let status = model.statusBadge {
                        Text(status)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding()
            .frame(width: 370, alignment: .topLeading)
            Divider()
            // Правая область перетаскивания и предпросмотра
            VStack(spacing: 12) {
                Group {
                    if let image = model.image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(24)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "macwindow.badge.plus")
                                .font(.system(size: 32))
                                .foregroundStyle(.secondary)
                            Text(L("Перетащите сюда изображение PNG или JPEG"))
                                .font(.headline)
                            Text(L("или нажмите «Открыть…», «Вставить» или «Снимок области»"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(
                    isDropTarget
                    ? Color.accentColor.opacity(0.18)
                    : Color.secondary.opacity(0.08)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(
                            isDropTarget ? Color.accentColor : Color.secondary.opacity(0.4),
                            style: StrokeStyle(lineWidth: 2, dash: [8])
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
                if let imageURL = model.imageURL {
                    Text(imageURL.path())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTarget) { providers in
                handleDrop(providers: providers)
            }
        }
    }
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url {
                        Task { @MainActor in model.loadImage(from: url) }
                    }
                }
                return true
            }
            if provider.canLoadObject(ofClass: NSImage.self) {
                _ = provider.loadObject(ofClass: NSImage.self) { obj, _ in
                    if let img = obj as? NSImage {
                        Task { @MainActor in
                            model.imageURL = nil
                            model.image = img
                        }
                    }
                }
                return true
            }
        }
        return false
    }
}
