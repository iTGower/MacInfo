import Foundation
import Combine
import AppKit
import SwiftUI
import UniformTypeIdentifiers
@MainActor
final class ScreenshotEditorController: ObservableObject {
    static let shared = ScreenshotEditorController()
    private var quickCardWindow: NSPanel?
    private let quickCardTimeout: TimeInterval = 15 // 0 = не закрывать автоматически
    private var quickDismissTask: Task<Void, Never>?
    private var isHoveringQuickCard = false
    private var pinnedWindows: [NSWindow] = []
    private var editorWindow: NSWindow?
    private init() {}
    private var countdownWindow: NSPanel?
    private var countdownTask: Task<Void, Never>?

    func scheduleDelayedScreenshot(seconds: Int, action: @escaping @MainActor () -> Void) {
        cancelDelayedScreenshot()
        let sf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let rect = NSRect(x: sf.maxX - 150, y: sf.maxY - 68, width: 132, height: 48)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        countdownWindow = panel

        countdownTask = Task { @MainActor [weak self] in
            for rem in stride(from: seconds, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                let badge = HStack(spacing: 8) {
                    Image(systemName: "timer").foregroundStyle(.orange)
                    Text("\(rem) с").font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit()
                    Button { self?.cancelDelayedScreenshot() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.ultraThickMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                panel.contentView = NSHostingView(rootView: badge)
                panel.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            self?.cancelDelayedScreenshot()
            try? await Task.sleep(for: .milliseconds(120))
            action()
        }
    }

    func cancelDelayedScreenshot() {
        countdownTask?.cancel()
        countdownWindow?.close()
        countdownWindow = nil
    }

    func handleNewScreenshot(at url: URL) {
        let showCard = UserDefaults.standard.object(forKey: "macinfo_show_quick_shot_card") as? Bool ?? true
        if showCard { presentQuickCard(for: url) }
    }
    func presentQuickCard(for url: URL) {
        guard let image = NSImage(contentsOf: url) else { return }
        quickCardWindow?.close()
        quickDismissTask?.cancel()
        let sf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let rect = NSRect(x: sf.minX + 18, y: sf.minY + 18, width: 290, height: 186)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = QuickScreenshotCardView(
            image: image,
            fileURL: url,
            onEdit: { [weak self] in self?.dismissQuickCard(); self?.openEditor(for: url) },
            onPin: { [weak self] in self?.dismissQuickCard(); self?.pinImageOnScreen(image) },
            onRedactSensitive: { [weak self] in
                Task { @MainActor in
                    let rects = await ScreenshotVisionTools.detectSensitiveNormalizedRects(in: image)
                    let anns = rects.map { r in
                        ScreenshotAnnotation(tool: .redact, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: .black, lineWidth: 3, redactStyle: .blur)
                    }
                    let rendered = ScreenshotVisionTools.renderComposite(baseImage: image, annotations: anns, backdrop: BackdropPreset.presets[0], padding: 0, cornerRadius: 0, borderWidth: 0)
                    self?.saveImage(rendered, to: url)
                    self?.copyImageToClipboard(rendered)
                    self?.dismissQuickCard()
                }
            },
            onOCR: { [weak self] in
                Task { @MainActor in
                    let text = await ScreenshotVisionTools.recognizeText(in: image)
                    if !text.isEmpty {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    self?.dismissQuickCard()
                }
            },
            onDelete: { [weak self] in
                NSWorkspace.shared.recycle([url], completionHandler: nil)
                self?.dismissQuickCard()
            },
            onClose: { [weak self] in self?.dismissQuickCard() }
        )
        panel.contentView = NSHostingView(rootView: view)
        panel.orderFrontRegardless()
        quickCardWindow = panel
        isHoveringQuickCard = false
        scheduleDismiss()
    }
    func setQuickCardHovering(_ hovering: Bool) {
        isHoveringQuickCard = hovering
        scheduleDismiss()
    }

    private func scheduleDismiss() {
        quickDismissTask?.cancel()
        guard quickCardTimeout > 0, !isHoveringQuickCard else { return }
        let delay = quickCardTimeout
        quickDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, self?.isHoveringQuickCard == false else { return }
            self?.dismissQuickCard()
        }
    }

    func dismissQuickCard() {
        quickDismissTask?.cancel()
        quickCardWindow?.close()
        quickCardWindow = nil
    }
    func pinImageOnScreen(_ image: NSImage) {
        let aspect = image.size.height / max(1, image.size.width)
        let w: CGFloat = min(460, max(240, image.size.width * 0.5))
        let h: CGFloat = w * aspect
        let sf = NSScreen.main?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)
        let rect = NSRect(x: sf.midX - w * 0.5, y: sf.midY - h * 0.5, width: w, height: h)
        let win = NSPanel(contentRect: rect, styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        win.level = .floating
        win.isMovableByWindowBackground = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = PinnedScreenshotView(image: image) { [weak self, weak win] in
            if let win { win.close(); self?.pinnedWindows.removeAll { $0 === win } }
        }
        win.contentView = NSHostingView(rootView: view)
        win.orderFrontRegardless()
        pinnedWindows.append(win)
    }
    func openClipboardImage() {
        guard let img = NSPasteboard.general.readObjects(forClasses: Array(arrayLiteral: NSImage.self), options: nil)?.first as? NSImage else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/MacInfo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = dir.appendingPathComponent("Clip_\(fmt.string(from: Date())).png")
        saveImage(img, to: url)
        openEditor(for: url)
    }
    func openFromFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Array(arrayLiteral: .png, .jpeg, .heic, .tiff)
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/MacInfo")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { openEditor(for: url) }
    }
    func openEditor(for url: URL) {
        guard let image = NSImage(contentsOf: url) else { return }
        editorWindow?.close()
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        win.title = "MacInfo — \(url.lastPathComponent)"
        win.center()
        win.isReleasedWhenClosed = false
        let editorView = ScreenshotEditorView(sourceURL: url, sourceImage: image, onPin: { [weak self] finalImg in self?.pinImageOnScreen(finalImg) }, onDone: { [weak win] in win?.close() })
        win.contentView = NSHostingView(rootView: editorView)
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        editorWindow = win
    }
    func saveImage(_ image: NSImage, to url: URL) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url, options: .atomic)
    }
    func copyImageToClipboard(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(Array(arrayLiteral: image))
    }
}
private struct QuickScreenshotCardView: View {
    let image: NSImage
    let fileURL: URL
    let onEdit: () -> Void
    let onPin: () -> Void
    let onRedactSensitive: () -> Void
    let onOCR: () -> Void
    let onDelete: () -> Void
    let onClose: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .onTapGesture { onEdit() }
                    .onDrag { NSItemProvider(contentsOf: fileURL) ?? NSItemProvider(object: image) }
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white, .black.opacity(0.65))
                }
                .buttonStyle(.plain)
                .padding(5)
            }
            HStack(spacing: 6) {
                Button(action: onEdit) {
                    Label { Text(L("Редактор")) } icon: { Image(systemName: "pencil.and.outline") }
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button(action: onPin) { Image(systemName: "pin") }
                    .buttonStyle(.bordered).controlSize(.small)
                Button(action: onRedactSensitive) { Image(systemName: "eye.slash") }
                    .buttonStyle(.bordered).controlSize(.small)
                Button(action: onOCR) { Image(systemName: "text.viewfinder") }
                    .buttonStyle(.bordered).controlSize(.small)
                Spacer()
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(10)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.15), lineWidth: 1))
    }
}
private struct PinnedScreenshotView: View {
    let image: NSImage
    let onClose: () -> Void
    @State private var hovered = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.35), lineWidth: 1))
            if hovered {
                HStack(spacing: 6) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects(Array(arrayLiteral: image))
                    } label: {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .buttonStyle(.plain)
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white, .black.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
            }
        }
        .onHover { hovered = $0 }
    }
}
private struct NativeImageDragButton: NSViewRepresentable {
    let fileName: String
    let previewProvider: () -> NSImage
    let fullImageProvider: () -> NSImage

    func makeNSView(context: Context) -> DraggableExportNSView {
        let v = DraggableExportNSView()
        v.fileName = fileName
        v.previewProvider = previewProvider
        v.fullImageProvider = fullImageProvider
        return v
    }

    func updateNSView(_ nsView: DraggableExportNSView, context: Context) {
        nsView.fileName = fileName
        nsView.previewProvider = previewProvider
        nsView.fullImageProvider = fullImageProvider
    }
}

private final class DraggableExportNSView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var fileName: String = "Screenshot.png"
    var previewProvider: (() -> NSImage)?
    var fullImageProvider: (() -> NSImage)?
    private let exportQueue: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor

        let titleStr: String = Bundle.main.localizedString(forKey: "Перетащить", value: "Drag", table: nil)
        let label = NSTextField(labelWithString: titleStr)
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = NSColor.labelColor

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: nil)
        icon.contentTintColor = NSColor.labelColor

        let stack = NSStackView(views: Array(arrayLiteral: icon, label))
        stack.orientation = .horizontal
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate(Array(arrayLiteral:
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ))
    }

    required init?(coder: NSCoder) { fatalError() }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func mouseDragged(with event: NSEvent) {
        let provider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
        let item = NSDraggingItem(pasteboardWriter: provider)
        let thumb = previewProvider?() ?? NSImage()
        item.setDraggingFrame(NSRect(x: 0, y: 0, width: 130, height: 84), contents: thumb)
        beginDraggingSession(with: Array(arrayLiteral: item), event: event, source: self)
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        fileName
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        exportQueue
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        DispatchQueue.main.async {
            guard let fullImage = self.fullImageProvider?() else {
                completionHandler(nil)
                return
            }
            self.exportQueue.addOperation {
                if let tiff = fullImage.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    do {
                        try png.write(to: url, options: .atomic)
                        completionHandler(nil)
                    } catch {
                        completionHandler(error)
                    }
                } else {
                    completionHandler(nil)
                }
            }
        }
    }
}

struct ScreenshotEditorView: View {
    let sourceURL: URL
    @State private var workingImage: NSImage
    @State private var previewBaseImage: NSImage
    @State private var selectedAnnotationID: UUID?
    let onPin: (NSImage) -> Void
    let onDone: () -> Void
    @State private var selectedTool: AnnotationTool = .move
    @State private var selectedColor: Color = .red
    @State private var lineWidth: CGFloat = 4
    @State private var redactStyle: RedactStyle = .blur
    @State private var redactCircular: Bool = false
    @State private var redactBrush: Bool = false
    @State private var healBrushSize: CGFloat = 34
    @State private var manualCropRect: CGRect? = nil
    @State private var perspectiveCropMode: Bool = false
    @State private var perspectiveCorners: [CGPoint] = [
        CGPoint(x: 0.12, y: 0.12), CGPoint(x: 0.88, y: 0.12),
        CGPoint(x: 0.88, y: 0.88), CGPoint(x: 0.12, y: 0.88)
    ]
    @State private var draggedPerspectiveCorner: Int? = nil
    @State private var annotations: Array<ScreenshotAnnotation> = Array()
    @State private var activeDraft: ScreenshotAnnotation?
    @State private var draggedAnnotationIndex: Int?
    @State private var activeResizeCorner: String?
    @State private var lastDragNormalized: CGPoint?
    @State private var counterIndex = 1
    @State private var textInput: String = "Примечание"
    @State private var textFontSize: CGFloat = 24
    @State private var textIsBold: Bool = true
    @State private var textIsItalic: Bool = false
    @State private var textHasBackground: Bool = true
    @State private var textFontDesign: String = "default"
    @State private var canvasZoom: CGFloat = 1.0
    @State private var inspectorTab: Int = 0
    @State private var selectedBackdrop: BackdropPreset = BackdropPreset.presets.first!
    @State private var padding: CGFloat = 24
    @State private var cornerRadius: CGFloat = 12
    @State private var borderWidth: CGFloat = 1
    @State private var shadowOpacity: Double = 0.35
    @State private var watermarkEnabled: Bool = false
    @State private var watermarkText: String = "MacInfo"
    @State private var watermarkPosition: Int = 0
    @State private var watermarkOpacity: Double = 0.82
    @State private var adjustments = ImageAdjustments()
    @State private var isDetectingSensitive = false
    @State private var isProcessingVision = false
    @State private var agentPrompt: String = ""
    @State private var agentStatusText: String?
    @State private var isRunningAgent = false
    private struct EditorUndoSnapshot {
        let image: NSImage
        let annotations: [ScreenshotAnnotation]
        let counterIndex: Int
    }
    @State private var undoStack: [EditorUndoSnapshot] = []

    private func pushUndo() {
        undoStack.append(EditorUndoSnapshot(image: workingImage, annotations: annotations, counterIndex: counterIndex))
        if undoStack.count > 25 { undoStack.removeFirst() }
    }

    private func performUndo() {
        guard let last = undoStack.popLast() else { return }
        workingImage = last.image
        previewBaseImage = ScreenshotVisionTools.downscaled(last.image, maxDimension: 1400)
        annotations = last.annotations
        counterIndex = last.counterIndex
        selectedAnnotationID = nil
    }
    @State private var ocrCopied = false
    @State private var ai = LocalAIService.shared
    @State private var aiOCRResult: String?
    @State private var isAnalyzingOCR = false
    private let palette: Array<Color> = Array(arrayLiteral: .red, .orange, .yellow, .green, .blue, .purple, .white, .black)
    private let solidBackdrops: Array<NSColor> = Array(arrayLiteral: .white, .black, .systemBlue, .systemIndigo, .systemPink, .systemOrange, .systemTeal, .darkGray)
    init(sourceURL: URL, sourceImage: NSImage, onPin: @escaping (NSImage) -> Void, onDone: @escaping () -> Void) {
        self.sourceURL = sourceURL
        _workingImage = State(initialValue: sourceImage)
        _previewBaseImage = State(initialValue: ScreenshotVisionTools.downscaled(sourceImage, maxDimension: 1400))
        self.onPin = onPin
        self.onDone = onDone
    }
    private var previewImage: NSImage {
        var all = annotations
        if let draft = activeDraft { all.append(draft) }
        return ScreenshotVisionTools.renderComposite(baseImage: previewBaseImage, referenceWidth: 1400, adjustments: adjustments, annotations: all, selectedID: selectedAnnotationID, backdrop: selectedBackdrop, padding: padding, cornerRadius: cornerRadius, borderWidth: borderWidth, shadowOpacity: shadowOpacity, watermarkText: watermarkEnabled ? watermarkText : "", watermarkPosition: watermarkPosition, watermarkOpacity: watermarkOpacity)
    }
    private var renderedImage: NSImage {
        ScreenshotVisionTools.renderComposite(baseImage: workingImage, referenceWidth: 1400, adjustments: adjustments, annotations: annotations, selectedID: nil, backdrop: selectedBackdrop, padding: padding, cornerRadius: cornerRadius, borderWidth: borderWidth, shadowOpacity: shadowOpacity, watermarkText: watermarkEnabled ? watermarkText : "", watermarkPosition: watermarkPosition, watermarkOpacity: watermarkOpacity)
    }
    private func runScreenshotAgent() {
        let query = agentPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isRunningAgent else { return }
        isRunningAgent = true
        agentStatusText = L("Планирование шагов…")

        Task { @MainActor in
            defer {
                isRunningAgent = false
                isProcessingVision = false
                isDetectingSensitive = false
                isAnalyzingOCR = false
            }
            let steps = await ScreenshotAgentService.shared.planActions(for: query)
            if !steps.isEmpty { pushUndo() }
            guard !steps.isEmpty else {
                agentStatusText = L("Не удалось распознать команду. Попробуйте: «скрой лица, обрежь по окну и переведи».")
                return
            }

            for (idx, step) in steps.enumerated() {
                agentStatusText = "\(L("Шаг")) \(idx + 1)/\(steps.count): \(step.localizedTitle)…"
                switch step {
                case .autoCrop:
                    if let cropped = await ScreenshotVisionTools.autoCropWindow(from: workingImage) {
                        workingImage = cropped
                        previewBaseImage = ScreenshotVisionTools.downscaled(cropped, maxDimension: 1400)
                        annotations.removeAll()
                    }
                case .removeBg:
                    if let cut = await ScreenshotVisionTools.removeBackground(from: workingImage) {
                        workingImage = cut
                        previewBaseImage = ScreenshotVisionTools.downscaled(cut, maxDimension: 1400)
                    }
                case .redactAll:
                    let regions = await ScreenshotVisionTools.detectSensitiveRegions(in: workingImage, mode: .all)
                    appendUniqueRedactions(regions)
                case .redactFaces:
                    let regions = await ScreenshotVisionTools.detectSensitiveRegions(in: workingImage, mode: .facesOnly)
                    appendUniqueRedactions(regions)
                case .redactPasswords:
                    let regions = await ScreenshotVisionTools.detectSensitiveRegions(in: workingImage, mode: .passwordsAndKeys)
                    appendUniqueRedactions(regions)
                case .redactContacts:
                    let regions = await ScreenshotVisionTools.detectSensitiveRegions(in: workingImage, mode: .contactsAndIPs)
                    appendUniqueRedactions(regions)
                case .redactNames:
                    let regions = await ScreenshotVisionTools.detectContactNameRects(in: workingImage).map { ScreenshotVisionTools.SensitiveRegion(rect: $0, isCircular: false) }
                    appendUniqueRedactions(regions)
                case .deepScan:
                    let composite = ScreenshotVisionTools.renderComposite(baseImage: workingImage, referenceWidth: max(workingImage.size.width, 1400), adjustments: adjustments, annotations: annotations, selectedID: nil, backdrop: selectedBackdrop, padding: 0, cornerRadius: 0, borderWidth: 0, shadowOpacity: 0)
                    let regions = await ScreenshotVisionTools.detectSensitiveRegions(in: composite, mode: .deepScan)
                    appendUniqueRedactions(regions)
                case .beautify:
                    selectedBackdrop = ScreenshotVisionTools.adaptiveBackdrop(for: workingImage)
                    if padding < 24 { padding = 28 }
                    if cornerRadius < 10 { cornerRadius = 14 }
                case .ocrCopy:
                    let txt = await ScreenshotVisionTools.recognizeText(in: workingImage)
                    if !txt.isEmpty {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(txt, forType: .string)
                        ocrCopied = true
                    }
                case .aiExplain:
                    let txt = await ScreenshotVisionTools.recognizeText(in: workingImage)
                    if !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let prompt = "You are an AI assistant inside a macOS screenshot editor. Given OCR text from a screenshot, translate it if it is in another language, or briefly explain the error, code, or UI and how to solve it. Answer strictly in the user's selected app language."
                        if let reply = try? await ai.ask(systemPrompt: prompt, userContent: txt) {
                            aiOCRResult = reply
                        }
                    }
                }
            }
            agentStatusText = "\(L("Готово")) (\(steps.count))"
            agentPrompt = ""
        }
    }

    private func runRemoveBackground() {
        isProcessingVision = true
        Task { @MainActor in
            if let cut = await ScreenshotVisionTools.removeBackground(from: workingImage) {
                pushUndo()
                workingImage = cut
                previewBaseImage = ScreenshotVisionTools.downscaled(cut, maxDimension: 1400)
            }
            isProcessingVision = false
        }
    }

    private func runAutoCrop() {
        isProcessingVision = true
        Task { @MainActor in
            if let cropped = await ScreenshotVisionTools.autoCropWindow(from: workingImage) {
                pushUndo()
                workingImage = cropped
                previewBaseImage = ScreenshotVisionTools.downscaled(cropped, maxDimension: 1400)
                annotations.removeAll()
            }
            isProcessingVision = false
        }
    }

    private func appendUniqueRedactions(_ regions: [ScreenshotVisionTools.SensitiveRegion]) {
        for item in regions {
            let r = item.rect
            let alreadyCovered = annotations.contains { ann in
                guard ann.tool == .redact else { return false }
                let existing = CGRect(
                    x: min(ann.start.x, ann.end.x),
                    y: min(ann.start.y, ann.end.y),
                    width: abs(ann.end.x - ann.start.x),
                    height: abs(ann.end.y - ann.start.y)
                )
                let inter = existing.intersection(r)
                guard !inter.isNull else { return false }
                let minArea = min(existing.width * existing.height, r.width * r.height)
                return minArea > 0 && ((inter.width * inter.height) / minArea) > 0.45
            }
            if !alreadyCovered {
                annotations.append(ScreenshotAnnotation(tool: .redact, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: .black, lineWidth: 3, redactStyle: redactStyle, isCircular: item.isCircular))
            }
        }
    }

    private func runPrivacyAgent(mode: ScreenshotVisionTools.SensitiveDetectionMode) {
        isDetectingSensitive = true
        Task { @MainActor in
            pushUndo()
            let sourceImg = (mode == .deepScan) ? ScreenshotVisionTools.renderComposite(
                baseImage: workingImage,
                referenceWidth: max(workingImage.size.width, 1400),
                adjustments: adjustments,
                annotations: annotations,
                selectedID: nil,
                backdrop: selectedBackdrop,
                padding: 0,
                cornerRadius: 0,
                borderWidth: 0,
                shadowOpacity: 0
            ) : workingImage
            let regions = (mode == .namesOnly) ? await ScreenshotVisionTools.detectContactNameRects(in: sourceImg).map { ScreenshotVisionTools.SensitiveRegion(rect: $0, isCircular: false) } : await ScreenshotVisionTools.detectSensitiveRegions(in: sourceImg, mode: mode)
            appendUniqueRedactions(regions)
            isDetectingSensitive = false
        }
    }
    private func finishAndSave() {
        let finalImg = renderedImage
        let dstURL = sourceURL
        onDone()
        DispatchQueue.global(qos: .userInitiated).async {
            if let tiff = finalImg.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dstURL, options: .atomic)
            }
            DispatchQueue.main.async { ScreenshotEditorController.shared.copyImageToClipboard(finalImg) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Menu {
                    Button { pushUndo(); workingImage = ScreenshotVisionTools.transformImage(workingImage, rotateDegrees: -90); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Повернуть влево")) }
                    Button { pushUndo(); workingImage = ScreenshotVisionTools.transformImage(workingImage, rotateDegrees: 90); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Повернуть вправо")) }
                    Divider()
                    Button { pushUndo(); workingImage = ScreenshotVisionTools.transformImage(workingImage, flipH: true); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Отразить по горизонтали")) }
                    Button { pushUndo(); workingImage = ScreenshotVisionTools.transformImage(workingImage, flipV: true); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Отразить по вертикали")) }
                } label: { Image(systemName: "crop.rotate").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 24) }.menuStyle(.borderlessButton).frame(width: 30)
                Menu {
                    Button { ScreenshotEditorController.shared.openClipboardImage() } label: { Text(L("Вставить из буфера обмена")) }
                    Button { ScreenshotEditorController.shared.openFromFilePanel() } label: { Text(L("Выбрать из файла…")) }
                } label: { Image(systemName: "photo.badge.plus").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 24) }.menuStyle(.borderlessButton).frame(width: 30)
                Divider().frame(height: 18)
                if selectedTool == .text {
                    HStack(spacing: 6) {
                        TextField("", text: $textInput).textFieldStyle(.roundedBorder).frame(width: 140)
                            .onChange(of: textInput) { _, val in if let id = selectedAnnotationID, let i = annotations.firstIndex(where: { $0.id == id }), annotations[i].tool == .text { annotations[i].text = val } }
                        Picker("", selection: $textFontDesign) { Text("Sans").tag("default"); Text("Round").tag("rounded"); Text("Mono").tag("mono"); Text("Serif").tag("serif") }.labelsHidden().frame(width: 74)
                        Stepper(value: $textFontSize, in: 12...72, step: 2) { Text("\(Int(textFontSize)) pt").font(.caption.monospacedDigit()).frame(width: 36) }
                        Button { textIsBold.toggle(); if let id = selectedAnnotationID, let i = annotations.firstIndex(where: { $0.id == id }), annotations[i].tool == .text { annotations[i].isBold = textIsBold } } label: { Text("B").font(.system(size: 12, weight: .bold)).frame(width: 22, height: 22).background(textIsBold ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(textIsBold ? .white : .primary) }.buttonStyle(.plain)
                        Button { textIsItalic.toggle(); if let id = selectedAnnotationID, let i = annotations.firstIndex(where: { $0.id == id }), annotations[i].tool == .text { annotations[i].isItalic = textIsItalic } } label: { Text("I").font(.system(size: 12).italic()).frame(width: 22, height: 22).background(textIsItalic ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(textIsItalic ? .white : .primary) }.buttonStyle(.plain)
                        Button { textHasBackground.toggle(); if let id = selectedAnnotationID, let i = annotations.firstIndex(where: { $0.id == id }), annotations[i].tool == .text { annotations[i].hasTextBackground = textHasBackground } } label: { Image(systemName: "rectangle.fill").font(.system(size: 11)).frame(width: 22, height: 22).background(textHasBackground ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(textHasBackground ? .white : .primary) }.buttonStyle(.plain)
                    }
                } else if selectedTool == .redact {
                    HStack(spacing: 8) {
                        Picker("", selection: $redactStyle) { Text(L("Размытие")).tag(RedactStyle.blur); Text(L("Удаление")).tag(RedactStyle.heal); Text(L("Пикселизация")).tag(RedactStyle.pixelate); Text(L("Заливка")).tag(RedactStyle.solid) }.labelsHidden().frame(width: 125)
                        Button { redactBrush = false; redactCircular = false } label: {
                            Image(systemName: "rectangle.dashed").font(.system(size: 11)).frame(width: 26, height: 22)
                                .background((!redactBrush && !redactCircular) ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle((!redactBrush && !redactCircular) ? .white : .primary)
                        }.buttonStyle(.plain).help(L("Прямоугольник"))
                        Button { redactBrush = false; redactCircular = true } label: {
                            Image(systemName: "circle.dashed").font(.system(size: 11)).frame(width: 26, height: 22)
                                .background((!redactBrush && redactCircular) ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle((!redactBrush && redactCircular) ? .white : .primary)
                        }.buttonStyle(.plain).help(L("Круг"))
                        Button { redactBrush = true; redactStyle = .heal } label: {
                            Image(systemName: "paintbrush.pointed.fill").font(.system(size: 11)).frame(width: 26, height: 22)
                                .background(redactBrush ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(redactBrush ? .white : .primary)
                        }.buttonStyle(.plain).help(L("Кисть выделения"))

                        if redactBrush {
                            Divider().frame(height: 16)
                            Text(L("Размер")).font(.caption).foregroundStyle(.secondary)
                            Slider(value: $healBrushSize, in: 12...90, step: 2).frame(width: 85)
                            Text("\(Int(healBrushSize))").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 24)
                        }
                    }
                                } else if selectedTool == .crop {
                    HStack(spacing: 8) {
                        Picker("", selection: $perspectiveCropMode) {
                            Text(L("Рамка")).tag(false); Text(L("Перспектива")).tag(true)
                        }.pickerStyle(.segmented).frame(width: 175)
                        if perspectiveCropMode {
                            Text(L("Перетащите 4 угла")).font(.caption).foregroundStyle(.secondary)
                            Button {
                                if let warped = ScreenshotVisionTools.perspectiveCrop(from: workingImage, normalizedCorners: perspectiveCorners) {
                                    pushUndo(); workingImage = warped
                                    previewBaseImage = ScreenshotVisionTools.downscaled(warped, maxDimension: 1400)
                                    annotations.removeAll()
                                }
                                perspectiveCorners = [CGPoint(x: 0.12, y: 0.12), CGPoint(x: 0.88, y: 0.12), CGPoint(x: 0.88, y: 0.88), CGPoint(x: 0.12, y: 0.88)]
                                selectedTool = .move
                            } label: { Label(L("Выровнять"), systemImage: "checkmark") }.buttonStyle(.borderedProminent).controlSize(.small)
                        } else if let cropNorm = manualCropRect, cropNorm.width > 0.02, cropNorm.height > 0.02 {
                            Button {
                                if let cg = workingImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                                    let w = CGFloat(cg.width), h = CGFloat(cg.height)
                                    let px = CGRect(x: cropNorm.minX * w, y: cropNorm.minY * h, width: cropNorm.width * w, height: cropNorm.height * h).integral
                                    if let cut = cg.cropping(to: px) {
                                        pushUndo(); let newImg = NSImage(cgImage: cut, size: NSSize(width: cut.width, height: cut.height))
                                        workingImage = newImg; previewBaseImage = ScreenshotVisionTools.downscaled(newImg, maxDimension: 1400); annotations.removeAll()
                                    }
                                }
                                manualCropRect = nil; selectedTool = .move
                            } label: { Label(L("Применить"), systemImage: "checkmark") }.buttonStyle(.borderedProminent).controlSize(.small)
                            Button(L("Сбросить")) { manualCropRect = nil }.buttonStyle(.bordered).controlSize(.small)
                        } else {
                            Text(L("Выделите область на снимке")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if selectedTool != .move {
                    HStack(spacing: 6) {
                        Text(L("Толщина")).font(.caption).foregroundStyle(.secondary)
                        Slider(value: $lineWidth, in: 1...14, step: 1).frame(width: 90)
                        Text("\(Int(lineWidth)) pt").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { performUndo() } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(.bordered).controlSize(.small).keyboardShortcut("z", modifiers: .command).disabled(undoStack.isEmpty)
                Button { pushUndo(); annotations.removeAll(); counterIndex = 1 } label: { Image(systemName: "trash") }.buttonStyle(.bordered).controlSize(.small).disabled(annotations.isEmpty)
                Divider().frame(height: 18)
                Button { ScreenshotEditorController.shared.copyImageToClipboard(renderedImage) } label: { Label(L("Скопировать"), systemImage: "doc.on.doc") }.buttonStyle(.bordered).controlSize(.small)
                Button { ScreenshotEditorController.shared.saveImage(renderedImage, to: sourceURL); ScreenshotEditorController.shared.copyImageToClipboard(renderedImage) } label: { Label(L("Сохранить"), systemImage: "square.and.arrow.down") }.buttonStyle(.bordered).controlSize(.small)
                Button(action: finishAndSave) { Text(L("Готово")).fontWeight(.semibold) }.buttonStyle(.borderedProminent).controlSize(.small)
            }.padding(.horizontal, 12).padding(.vertical, 7).background(Color(nsColor: .windowBackgroundColor))
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 6) {
                    ForEach(AnnotationTool.allCases) { tool in
                        Button { selectedTool = tool } label: {
                            Image(systemName: tool.symbol).font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 30)
                                .background(selectedTool == tool ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                .foregroundStyle(selectedTool == tool ? .white : .primary)
                        }.buttonStyle(.plain)
                    }
                    Divider().padding(.horizontal, 8).padding(.vertical, 2)
                    ForEach(palette, id: \.self) { c in
                        Circle().fill(c).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.primary.opacity(selectedColor == c ? 0.95 : 0.25), lineWidth: selectedColor == c ? 2 : 1))
                            .onTapGesture { selectedColor = c; if let id = selectedAnnotationID, let i = annotations.firstIndex(where: { $0.id == id }) { annotations[i].color = NSColor(c) } }
                    }
                    Spacer()
                }.padding(.vertical, 10).frame(width: 48).background(Color(nsColor: .windowBackgroundColor))
                Divider()
                GeometryReader { geo in
                    let preview = previewImage
                    ZStack {
                        Color(nsColor: .underPageBackgroundColor)
                        ScrollView([.horizontal, .vertical], showsIndicators: canvasZoom > 1.01) {
                            Image(nsImage: preview).resizable().scaledToFit()
                                .frame(width: max(100, (geo.size.width - 48) * canvasZoom), height: max(100, (geo.size.height - 48) * canvasZoom))
                                .padding(24)
                                .overlay(
                                    GeometryReader { imgGeo in
                                        Color.clear.contentShape(Rectangle())
                                            .gesture(
                                                DragGesture(minimumDistance: 0)
                                                    .onChanged { val in
                                                        let p = normalizedPoint(val.location, in: imgGeo.size)
                                                        if selectedTool == .move {
                                                            if draggedAnnotationIndex == nil {
                                                                let s = normalizedPoint(val.startLocation, in: imgGeo.size)
                                                                if let id = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == id }), let corner = hitTestCorner(of: annotations[idx], at: s) {
                                                                    draggedAnnotationIndex = idx; activeResizeCorner = corner
                                                                } else {
                                                                    activeResizeCorner = nil; draggedAnnotationIndex = hitTestAnnotation(at: s)
                                                                    selectedAnnotationID = draggedAnnotationIndex != nil ? annotations[draggedAnnotationIndex!].id : nil
                                                                }
                                                                lastDragNormalized = s
                                                            }
                                                            if let idx = draggedAnnotationIndex, let prev = lastDragNormalized {
                                                                let dx = p.x - prev.x, dy = p.y - prev.y
                                                                if let corner = activeResizeCorner { resizeAnnotation(at: idx, corner: corner, to: p, dx: dx, dy: dy) }
                                                                else { moveAnnotation(at: idx, dx: dx, dy: dy) }
                                                                lastDragNormalized = p
                                                            }
                                                            return
                                                        }
                                                        if selectedTool == .crop {
                                                            if perspectiveCropMode {
                                                                if draggedPerspectiveCorner == nil {
                                                                    let s = normalizedPoint(val.startLocation, in: imgGeo.size)
                                                                    var bestIdx = 0; var bestDist = CGFloat.infinity
                                                                    for (i, c) in perspectiveCorners.enumerated() {
                                                                        let d = hypot(c.x - s.x, c.y - s.y)
                                                                        if d < bestDist { bestDist = d; bestIdx = i }
                                                                    }
                                                                    draggedPerspectiveCorner = bestIdx
                                                                }
                                                                if let idx = draggedPerspectiveCorner {
                                                                    perspectiveCorners[idx] = CGPoint(x: max(0, min(1, p.x)), y: max(0, min(1, p.y)))
                                                                }
                                                            } else {
                                                                let s = normalizedPoint(val.startLocation, in: imgGeo.size)
                                                                manualCropRect = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
                                                            }
                                                            return
                                                        }
                                                        if activeDraft == nil {
                                                            let s = normalizedPoint(val.startLocation, in: imgGeo.size)
                                                            activeDraft = ScreenshotAnnotation(tool: selectedTool, start: s, end: p, points: [s, p], color: NSColor(selectedColor), lineWidth: (selectedTool == .redact && redactBrush) ? healBrushSize : lineWidth, text: textInput, fontSize: textFontSize, isBold: textIsBold, isItalic: textIsItalic, hasTextBackground: textHasBackground, fontDesign: textFontDesign, counterValue: counterIndex, redactStyle: redactStyle, isCircular: (selectedTool == .redact ? redactCircular : false), isDraftPreview: true, isFreehandBrush: (selectedTool == .redact && redactBrush))
                                                        } else {
                                                            activeDraft?.end = p
                                                            if selectedTool == .pen || (selectedTool == .redact && redactBrush) { activeDraft?.points.append(p) }
                                                        }
                                                    }
                                                    .onEnded { _ in
                                                        if selectedTool == .crop { draggedPerspectiveCorner = nil; return }
                                                        if selectedTool == .move { draggedAnnotationIndex = nil; activeResizeCorner = nil; lastDragNormalized = nil; return }
                                                        if var done = activeDraft {
                                                            done.isDraftPreview = false
                                                            if done.tool == .redact && !done.isFreehandBrush {
                                                                let w = abs(done.end.x - done.start.x), h = abs(done.end.y - done.start.y)
                                                                if w < 0.008 && h < 0.008 {
                                                                    let aspect = max(0.3, workingImage.size.width / max(1, workingImage.size.height))
                                                                    let rx: CGFloat = done.isCircular ? 0.016 : 0.045, ry: CGFloat = (done.isCircular ? 0.016 : 0.013) * aspect
                                                                    let cx = done.start.x, cy = done.start.y
                                                                    done.start = CGPoint(x: max(0, cx - rx), y: max(0, cy - ry)); done.end = CGPoint(x: min(1, cx + rx), y: min(1, cy + ry))
                                                                }
                                                            }
                                                            pushUndo(); annotations.append(done); selectedAnnotationID = done.id
                                                            if done.tool == .counter { counterIndex += 1 }
                                                            if done.tool == .text { selectedTool = .move }
                                                        }
                                                        activeDraft = nil
                                                    }
                                            )
                                        if selectedTool == .crop && perspectiveCropMode && perspectiveCorners.count == 4 {
                                            let pts = perspectiveCorners.map { CGPoint(x: $0.x * imgGeo.size.width, y: $0.y * imgGeo.size.height) }
                                            ZStack {
                                                Path { path in
                                                    path.move(to: pts[0]); path.addLine(to: pts[1]); path.addLine(to: pts[2]); path.addLine(to: pts[3]); path.closeSubpath()
                                                }.fill(Color.accentColor.opacity(0.14))
                                                Path { path in
                                                    path.move(to: pts[0]); path.addLine(to: pts[1]); path.addLine(to: pts[2]); path.addLine(to: pts[3]); path.closeSubpath()
                                                }.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                                ForEach(0..<4, id: \.self) { i in
                                                    Circle().fill(Color.white).frame(width: 14, height: 14)
                                                        .overlay(Circle().stroke(Color.accentColor, lineWidth: 2.5))
                                                        .shadow(radius: 2).position(pts[i])
                                                }
                                            }.allowsHitTesting(false)
                                        }
                                        if selectedTool == .crop && !perspectiveCropMode, let cr = manualCropRect, cr.width > 0.005, cr.height > 0.005 {
                                            Rectangle()
                                                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                                .background(Color.accentColor.opacity(0.14))
                                                .frame(width: cr.width * imgGeo.size.width, height: cr.height * imgGeo.size.height)
                                                .position(x: cr.midX * imgGeo.size.width, y: cr.midY * imgGeo.size.height)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                )
                        }
                    }.frame(width: geo.size.width, height: geo.size.height)
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("", selection: $inspectorTab) {
                            Text("AI").tag(0); Text(L("Фон")).tag(1); Text(L("Коррекция")).tag(2)
                        }.pickerStyle(.segmented)

                        if inspectorTab == 0 {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 5) { Image(systemName: "wand.and.stars").foregroundStyle(.purple); Text(L("AI-агент редактора")).font(.caption.weight(.semibold)) }
                                HStack(spacing: 4) {
                                    TextField(L("Например: скрой лица, обрежь и переведи…"), text: $agentPrompt).textFieldStyle(.roundedBorder).font(.caption).onSubmit { runScreenshotAgent() }.disabled(isRunningAgent)
                                    Button { runScreenshotAgent() } label: {
                                        if isRunningAgent { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 16)) }
                                    }.buttonStyle(.plain).foregroundStyle(agentPrompt.trimmingCharacters(in: .whitespaces).isEmpty ? .secondary : Color.accentColor).disabled(isRunningAgent || agentPrompt.trimmingCharacters(in: .whitespaces).isEmpty)
                                }
                                if let status = agentStatusText { Text(status).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                            HStack(spacing: 4) {
                                Button { runPrivacyAgent(mode: .all) } label: {
                                    HStack(spacing: 5) { Image(systemName: "eye.slash.fill"); Text(isDetectingSensitive ? L("Поиск…") : L("Скрыть данные (AI)")).lineLimit(1) }.frame(maxWidth: .infinity)
                                }.buttonStyle(.bordered).disabled(isDetectingSensitive)
                                Menu {
                                    Button(L("Скрыть всё (пароли, почты, лица)")) { runPrivacyAgent(mode: .all) }
                                    Divider()
                                    Button(L("Только пароли и ключи")) { runPrivacyAgent(mode: .passwordsAndKeys) }
                                    Button(L("Только почты, телефоны и IP")) { runPrivacyAgent(mode: .contactsAndIPs) }
                                    Button(L("Только имена контактов")) { runPrivacyAgent(mode: .namesOnly) }
                                    Button(L("Только лица")) { runPrivacyAgent(mode: .facesOnly) }
                                    Divider()
                                    Button(L("Пройти повторно (детально)")) { runPrivacyAgent(mode: .deepScan) }
                                } label: { EmptyView() }.menuStyle(.borderedButton).fixedSize().disabled(isDetectingSensitive)
                            }
                            HStack(spacing: 6) {
                                Button { runRemoveBackground() } label: { HStack(spacing: 4) { Image(systemName: "person.crop.rectangle"); Text(L("Убрать фон")).lineLimit(1) }.frame(maxWidth: .infinity) }.buttonStyle(.bordered).disabled(isProcessingVision)
                                Button { runAutoCrop() } label: { HStack(spacing: 4) { Image(systemName: "viewfinder"); Text(L("Кроп")).lineLimit(1) }.frame(maxWidth: .infinity) }.buttonStyle(.bordered).disabled(isProcessingVision)
                            }
                            HStack(spacing: 6) {
                                Button { selectedTool = .redact; redactStyle = .blur; redactBrush = false } label: { HStack(spacing: 4) { Image(systemName: "eye.slash"); Text(L("Размыть")).lineLimit(1) }.frame(maxWidth: .infinity) }.buttonStyle(.bordered).tint(selectedTool == .redact && redactStyle != .heal ? .accentColor : nil)
                                Button { selectedTool = .redact; redactStyle = .heal; redactBrush = true } label: { HStack(spacing: 4) { Image(systemName: "bandage.fill"); Text(L("Удалить")).lineLimit(1) }.frame(maxWidth: .infinity) }.buttonStyle(.bordered).tint(selectedTool == .redact && redactStyle == .heal ? .accentColor : nil)
                            }
                            Button { Task { @MainActor in let txt = await ScreenshotVisionTools.recognizeText(in: workingImage); if !txt.isEmpty { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(txt, forType: .string); ocrCopied = true } } } label: {
                                HStack { Image(systemName: "text.viewfinder"); Text(L("Распознать текст (OCR)")) }.frame(maxWidth: .infinity)
                            }.buttonStyle(.bordered)
                            if ocrCopied { Text(L("Текст скопирован в буфер")).font(.caption2).foregroundStyle(.green) }
                            Button {
                                isAnalyzingOCR = true
                                Task { @MainActor in
                                    defer { isAnalyzingOCR = false }
                                    let txt = await ScreenshotVisionTools.recognizeText(in: workingImage)
                                    guard !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { aiOCRResult = L("На скриншоте не найден текст для анализа."); return }
                                    let prompt = "You are an AI assistant inside a macOS screenshot editor. Given OCR text from a screenshot, translate it if it is in another language, or briefly explain the error, code, or UI and how to solve it. Answer strictly in the user's selected app language."
                                    do { aiOCRResult = try await ai.ask(systemPrompt: prompt, userContent: txt) } catch { aiOCRResult = "Ошибка AI: \(error.localizedDescription)" }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if isAnalyzingOCR { ProgressView().controlSize(.small); Text(L("AI-анализ текста…")) } else { Image(systemName: "sparkles"); Text(L("AI: Перевод и разбор")) }
                                }.frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).disabled(isAnalyzingOCR || ai.installedModels.isEmpty)
                            if let ocrAnalysis = aiOCRResult {
                                VStack(alignment: .leading, spacing: 6) {
                                    ScrollView { Text(LocalizedStringKey(ocrAnalysis)).font(.caption).foregroundStyle(.primary.opacity(0.9)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 160)
                                    HStack {
                                        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ocrAnalysis, forType: .string) } label: { Label(L("Скопировать"), systemImage: "doc.on.doc").font(.caption2) }.buttonStyle(.plain)
                                        Spacer()
                                        Button(L("Закрыть")) { aiOCRResult = nil }.buttonStyle(.plain).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }.padding(8).background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                            }
                        } else if inspectorTab == 1 {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                                ForEach(BackdropPreset.presets) { preset in
                                    RoundedRectangle(cornerRadius: 8).fill(preset.isClear ? AnyShapeStyle(Color.primary.opacity(0.08)) : AnyShapeStyle(LinearGradient(colors: preset.colors.map { Color(nsColor: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing))).frame(height: 28)
                                        .overlay(Group { if preset.isClear { Image(systemName: "nosign").font(.caption).foregroundStyle(.secondary) } })
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selectedBackdrop.id == preset.id ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selectedBackdrop.id == preset.id ? 2 : 1))
                                        .onTapGesture { selectedBackdrop = preset }
                                }
                            }
                            Text(L("Сплошной цвет")).font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(Array(solidBackdrops.enumerated()), id: \.offset) { idx, col in
                                    Circle().fill(Color(nsColor: col)).frame(width: 18, height: 18).overlay(Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
                                        .onTapGesture { selectedBackdrop = BackdropPreset(id: "solid_\(idx)", colors: [col], isClear: false) }
                                }
                            }
                            Button { selectedBackdrop = ScreenshotVisionTools.adaptiveBackdrop(for: workingImage) } label: { Label { Text(L("Подстроить под скриншот")) } icon: { Image(systemName: "eyedropper") }.frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.small)
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Внутренние поля")); Spacer(); Text("\(Int(padding)) pt").foregroundStyle(.secondary) }.font(.caption); Slider(value: $padding, in: 0...80) }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Углы")); Spacer(); Text("\(Int(cornerRadius)) pt").foregroundStyle(.secondary) }.font(.caption); Slider(value: $cornerRadius, in: 0...32) }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Рамка")); Spacer(); Text("\(Int(borderWidth)) pt").foregroundStyle(.secondary) }.font(.caption); Slider(value: $borderWidth, in: 0...6) }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Тень")); Spacer(); Text("\(Int(shadowOpacity * 100))%").foregroundStyle(.secondary) }.font(.caption); Slider(value: $shadowOpacity, in: 0...0.8) }
                            Divider().padding(.vertical, 2)
                            Toggle(isOn: $watermarkEnabled) {
                                HStack(spacing: 5) {
                                    Image(systemName: "macwindow.on.rectangle").font(.caption)
                                    Text(L("Водяной знак")).font(.caption.weight(.semibold))
                                }
                            }.toggleStyle(.switch).controlSize(.small)

                            if watermarkEnabled {
                                TextField("MacInfo", text: $watermarkText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                Picker("", selection: $watermarkPosition) {
                                    Text(L("Справа")).tag(0)
                                    Text(L("Слева")).tag(1)
                                    Text(L("Сетка")).tag(2)
                                }.pickerStyle(.segmented)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack { Text(L("Прозрачность")); Spacer(); Text("\(Int(watermarkOpacity * 100))%").foregroundStyle(.secondary) }.font(.caption)
                                    Slider(value: $watermarkOpacity, in: 0.2...1.0)
                                }
                            }
                        } else {
                            HStack {
                                Button(L("Автоуровни")) { adjustments = ScreenshotVisionTools.computeAutoLevels(for: workingImage) }.buttonStyle(.borderedProminent).controlSize(.small)
                                Spacer()
                                Button { adjustments = ImageAdjustments() } label: { Text(L("Сбросить всё")).font(.caption).foregroundStyle(.secondary) }.buttonStyle(.plain)
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                                ForEach(PhotoFilterPreset.allCases) { f in
                                    Button { adjustments.filter = f } label: {
                                        Text(LocalizedStringKey(f.rawValue)).font(.caption2).frame(maxWidth: .infinity).padding(.vertical, 5)
                                            .background(adjustments.filter == f ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6)).foregroundStyle(adjustments.filter == f ? .white : .primary)
                                    }.buttonStyle(.plain)
                                }
                            }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Экспозиция")); Spacer(); Text(String(format: "%.2f EV", adjustments.exposure)).foregroundStyle(.secondary) }.font(.caption); Slider(value: $adjustments.exposure, in: -1.5...1.5) }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Яркость")); Spacer(); Text("\(Int(adjustments.brightness * 100))").foregroundStyle(.secondary) }.font(.caption); Slider(value: $adjustments.brightness, in: -0.4...0.4) }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Контрастность")); Spacer(); Text("\(Int((adjustments.contrast - 1) * 100))").foregroundStyle(.secondary) }.font(.caption); Slider(value: $adjustments.contrast, in: 0.6...1.5) }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Температура")); Spacer(); Text("\(Int(adjustments.temperature)) K").foregroundStyle(.secondary) }.font(.caption); Slider(value: $adjustments.temperature, in: 3500...9500) }
                            VStack(alignment: .leading, spacing: 3) { HStack { Text(L("Насыщенность")); Spacer(); Text("\(Int((adjustments.saturation - 1) * 100))").foregroundStyle(.secondary) }.font(.caption); Slider(value: $adjustments.saturation, in: 0...1.8) }
                        }
                        Divider()
                        HStack { Text(L("Слои")); Text("(\(annotations.count))") }.font(.subheadline.weight(.semibold))
                        ForEach(annotations.reversed()) { ann in
                            let isSel = (ann.id == selectedAnnotationID)
                            HStack {
                                Image(systemName: ann.tool.symbol).font(.caption)
                                Text(ann.tool == .text ? ann.text : ann.tool.rawValue.capitalized).font(.caption).lineLimit(1)
                                Spacer()
                                Button { pushUndo(); if selectedAnnotationID == ann.id { selectedAnnotationID = nil }; annotations.removeAll { $0.id == ann.id } } label: { Image(systemName: "xmark").font(.caption2) }.buttonStyle(.plain)
                            }.padding(.horizontal, 6).padding(.vertical, 4).background(isSel ? Color.accentColor.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(isSel ? Color.accentColor : Color.clear, lineWidth: 1)).contentShape(Rectangle()).onTapGesture { selectedAnnotationID = ann.id; selectedTool = .move }
                        }
                    }.padding(14)
                }.frame(width: 290).background(Color(nsColor: .windowBackgroundColor))
            }
            Divider()
            HStack(spacing: 12) {
                Button { onPin(renderedImage) } label: { Label(L("Закрепить"), systemImage: "pin") }.buttonStyle(.bordered).controlSize(.small)
                NativeImageDragButton(fileName: "Edited_\(sourceURL.lastPathComponent)", previewProvider: { previewImage }, fullImageProvider: { renderedImage }).frame(width: 118, height: 24)
                Text("\(Int(workingImage.size.width)) × \(Int(workingImage.size.height)) px").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    Button { canvasZoom = max(0.5, canvasZoom - 0.25) } label: { Image(systemName: "minus").font(.system(size: 10, weight: .bold)).frame(width: 18, height: 18) }.buttonStyle(.plain)
                    Button { canvasZoom = 1.0 } label: { Text("\(Int(canvasZoom * 100))%").font(.caption.monospacedDigit()).frame(minWidth: 38) }.buttonStyle(.plain)
                    Button { canvasZoom = min(3.0, canvasZoom + 0.25) } label: { Image(systemName: "plus").font(.system(size: 10, weight: .bold)).frame(width: 18, height: 18) }.buttonStyle(.plain)
                }.padding(.horizontal, 8).padding(.vertical, 3).background(Color.primary.opacity(0.06), in: Capsule())
            }.padding(.horizontal, 12).padding(.vertical, 6).background(Color(nsColor: .windowBackgroundColor))
        }
    }
    private func hitTestAnnotation(at pt: CGPoint) -> Int? {
        for idx in annotations.indices.reversed() {
            let ann = annotations[idx]
            if ann.tool == .text {
                let box = CGRect(x: ann.start.x - 0.03, y: ann.start.y - 0.03, width: 0.28, height: 0.09)
                if box.contains(pt) { return idx }
            } else if ann.tool == .counter {
                if hypot(pt.x - ann.start.x, pt.y - ann.start.y) <= 0.05 { return idx }
            } else {
                let minX = min(ann.start.x, ann.end.x) - 0.03
                let maxX = max(ann.start.x, ann.end.x) + 0.03
                let minY = min(ann.start.y, ann.end.y) - 0.03
                let maxY = max(ann.start.y, ann.end.y) + 0.03
                if pt.x >= minX && pt.x <= maxX && pt.y >= minY && pt.y <= maxY { return idx }
            }
        }
        return nil
    }
    private func annotationNormBounds(_ ann: ScreenshotAnnotation) -> CGRect {
        if ann.tool == .text {
            let str = ann.text.isEmpty ? "Text" : ann.text
            let font = NSFont.systemFont(ofSize: max(12, ann.fontSize), weight: ann.isBold ? .bold : .regular)
            let tSize = (str as NSString).size(withAttributes: [.font: font])
            let bw = max(1, previewBaseImage.size.width)
            let bh = max(1, previewBaseImage.size.height)
            return CGRect(x: ann.start.x - 10 / bw, y: ann.start.y - 6 / bh, width: (tSize.width + 20) / bw, height: (tSize.height + 12) / bh)
        } else if ann.tool == .counter {
            let r: CGFloat = max(0.03, ann.lineWidth * 0.007)
            return CGRect(x: ann.start.x - r, y: ann.start.y - r, width: r * 2, height: r * 2)
        }
        return CGRect(x: min(ann.start.x, ann.end.x), y: min(ann.start.y, ann.end.y), width: max(0.02, abs(ann.end.x - ann.start.x)), height: max(0.02, abs(ann.end.y - ann.start.y)))
    }
    private func hitTestCorner(of ann: ScreenshotAnnotation, at pt: CGPoint) -> String? {
        let b = annotationNormBounds(ann)
        let tol: CGFloat = 0.055
        let corners: Array<(String, CGPoint)> = Array(arrayLiteral:
            ("tl", CGPoint(x: b.minX, y: b.minY)),
            ("tr", CGPoint(x: b.maxX, y: b.minY)),
            ("bl", CGPoint(x: b.minX, y: b.maxY)),
            ("br", CGPoint(x: b.maxX, y: b.maxY))
        )
        for (name, c) in corners {
            if hypot(pt.x - c.x, pt.y - c.y) <= tol { return name }
        }
        return nil
    }
    private func resizeAnnotation(at idx: Int, corner: String, to pt: CGPoint, dx: CGFloat, dy: CGFloat) {
        guard annotations.indices.contains(idx) else { return }
        let tool = annotations[idx].tool
        if tool == .text {
            let signX: CGFloat = corner.contains("r") ? 1 : -1
            let signY: CGFloat = corner.contains("b") ? 1 : -1
            let delta = (dx * signX + dy * signY) * 260.0
            annotations[idx].fontSize = min(120, max(10, annotations[idx].fontSize + delta))
            return
        }
        if tool == .counter {
            let delta = (corner.contains("r") ? dx : -dx) * 80.0
            annotations[idx].lineWidth = min(20, max(2, annotations[idx].lineWidth + delta))
            return
        }
        var minX = min(annotations[idx].start.x, annotations[idx].end.x)
        var maxX = max(annotations[idx].start.x, annotations[idx].end.x)
        var minY = min(annotations[idx].start.y, annotations[idx].end.y)
        var maxY = max(annotations[idx].start.y, annotations[idx].end.y)
        let clampedX = min(0.99, max(0.01, pt.x))
        let clampedY = min(0.99, max(0.01, pt.y))
        if corner == "tl" { minX = min(clampedX, maxX - 0.02); minY = min(clampedY, maxY - 0.02) }
        else if corner == "tr" { maxX = max(clampedX, minX + 0.02); minY = min(clampedY, maxY - 0.02) }
        else if corner == "bl" { minX = min(clampedX, maxX - 0.02); maxY = max(clampedY, minY + 0.02) }
        else if corner == "br" { maxX = max(clampedX, minX + 0.02); maxY = max(clampedY, minY + 0.02) }
        if annotations[idx].tool == .arrow || annotations[idx].tool == .line {
            if corner == "tl" || corner == "bl" { annotations[idx].start.x = clampedX; annotations[idx].start.y = clampedY }
            else { annotations[idx].end.x = clampedX; annotations[idx].end.y = clampedY }
        } else {
            annotations[idx].start = CGPoint(x: minX, y: minY)
            annotations[idx].end = CGPoint(x: maxX, y: maxY)
        }
    }
    private func moveAnnotation(at idx: Int, dx: CGFloat, dy: CGFloat) {
        guard annotations.indices.contains(idx) else { return }
        annotations[idx].start.x = min(0.98, max(0.0, annotations[idx].start.x + dx))
        annotations[idx].start.y = min(0.98, max(0.0, annotations[idx].start.y + dy))
        annotations[idx].end.x = min(0.98, max(0.0, annotations[idx].end.x + dx))
        annotations[idx].end.y = min(0.98, max(0.0, annotations[idx].end.y + dy))
        for i in annotations[idx].points.indices {
            annotations[idx].points[i].x = min(0.98, max(0.0, annotations[idx].points[i].x + dx))
            annotations[idx].points[i].y = min(0.98, max(0.0, annotations[idx].points[i].y + dy))
        }
    }
    private func normalizedPoint(_ pt: CGPoint, in size: CGSize) -> CGPoint {
        let innerW = max(1, size.width - 40)
        let innerH = max(1, size.height - 40)
        let pad = selectedBackdrop.isClear ? 0 : padding
        let baseW = previewBaseImage.size.width
        let baseH = previewBaseImage.size.height
        let fullW = max(1, baseW + pad * 2)
        let fullH = max(1, baseH + pad * 2)
        let scale = min(innerW / fullW, innerH / fullH)
        let drawnFullW = fullW * scale
        let drawnFullH = fullH * scale
        let offsetX = (size.width - drawnFullW) * 0.5 + pad * scale
        let offsetY = (size.height - drawnFullH) * 0.5 + pad * scale
        let imgW = max(1, baseW * scale)
        let imgH = max(1, baseH * scale)
        return CGPoint(
            x: min(1, max(0, (pt.x - offsetX) / imgW)),
            y: min(1, max(0, (pt.y - offsetY) / imgH))
        )
    }
}
