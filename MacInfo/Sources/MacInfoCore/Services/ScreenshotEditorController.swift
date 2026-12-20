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
    @State private var adjustments = ImageAdjustments()
    @State private var isDetectingSensitive = false
    @State private var isProcessingVision = false
    @State private var agentPrompt: String = ""
    @State private var agentStatusText: String?
    @State private var isRunningAgent = false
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
        return ScreenshotVisionTools.renderComposite(baseImage: previewBaseImage, referenceWidth: 1400, adjustments: adjustments, annotations: all, selectedID: selectedAnnotationID, backdrop: selectedBackdrop, padding: padding, cornerRadius: cornerRadius, borderWidth: borderWidth, shadowOpacity: shadowOpacity)
    }
    private var renderedImage: NSImage {
        ScreenshotVisionTools.renderComposite(baseImage: workingImage, referenceWidth: 1400, adjustments: adjustments, annotations: annotations, selectedID: nil, backdrop: selectedBackdrop, padding: padding, cornerRadius: cornerRadius, borderWidth: borderWidth, shadowOpacity: shadowOpacity)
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
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Menu {
                    Button { workingImage = ScreenshotVisionTools.transformImage(workingImage, rotateDegrees: -90); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Повернуть влево")) }
                    Button { workingImage = ScreenshotVisionTools.transformImage(workingImage, rotateDegrees: 90); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Повернуть вправо")) }
                    Divider()
                    Button { workingImage = ScreenshotVisionTools.transformImage(workingImage, flipH: true); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Отразить по горизонтали")) }
                    Button { workingImage = ScreenshotVisionTools.transformImage(workingImage, flipV: true); previewBaseImage = ScreenshotVisionTools.downscaled(workingImage, maxDimension: 1400) } label: { Text(L("Отразить по вертикали")) }
                } label: { Image(systemName: "crop.rotate").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 26) }
                .menuStyle(.borderlessButton).frame(width: 32)
                Menu {
                    Button { ScreenshotEditorController.shared.openClipboardImage() } label: { Text(L("Вставить из буфера обмена")) }
                    Button { ScreenshotEditorController.shared.openFromFilePanel() } label: { Text(L("Выбрать из файла…")) }
                } label: { Image(systemName: "photo.badge.plus").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 26) }
                .menuStyle(.borderlessButton).frame(width: 32)
                Divider().frame(height: 20)
                ForEach(AnnotationTool.allCases) { tool in
                    Button { selectedTool = tool } label: {
                        Image(systemName: tool.symbol).font(.system(size: 13, weight: .semibold)).frame(width: 28, height: 26)
                            .background(selectedTool == tool ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(selectedTool == tool ? .white : .primary)
                    }.buttonStyle(.plain)
                }
                Divider().frame(height: 20)
                ForEach(palette, id: \.self) { c in
                    Circle().fill(c).frame(width: 15, height: 15)
                        .overlay(Circle().stroke(Color.primary.opacity(selectedColor == c ? 0.9 : 0.25), lineWidth: selectedColor == c ? 2 : 1))
                        .onTapGesture {
                            selectedColor = c
                            if let selID = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == selID }) {
                                annotations[idx].color = NSColor(c)
                            }
                        }
                }
                if selectedTool == .text {
                    HStack(spacing: 5) {
                        TextField("", text: $textInput).textFieldStyle(.roundedBorder).frame(width: 125)
                            .onChange(of: textInput) { _, val in
                                if let selID = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == selID }), annotations[idx].tool == .text {
                                    annotations[idx].text = val
                                }
                            }
                        Picker("", selection: $textFontDesign) {
                            Text("Sans").tag("default")
                            Text("Round").tag("rounded")
                            Text("Mono").tag("mono")
                            Text("Serif").tag("serif")
                        }.labelsHidden().frame(width: 72)
                        Stepper(value: $textFontSize, in: 12...72, step: 2) {
                            Text("\(Int(textFontSize))").font(.caption.monospacedDigit()).frame(width: 22)
                        }
                        Button { textIsBold.toggle(); if let selID = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == selID }), annotations[idx].tool == .text { annotations[idx].isBold = textIsBold } } label: {
                            Text("B").font(.system(size: 12, weight: .bold)).frame(width: 22, height: 22)
                                .background(textIsBold ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(textIsBold ? .white : .primary)
                        }.buttonStyle(.plain)
                        Button { textIsItalic.toggle(); if let selID = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == selID }), annotations[idx].tool == .text { annotations[idx].isItalic = textIsItalic } } label: {
                            Text("I").font(.system(size: 12).italic()).frame(width: 22, height: 22)
                                .background(textIsItalic ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(textIsItalic ? .white : .primary)
                        }.buttonStyle(.plain)
                        Button { textHasBackground.toggle(); if let selID = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == selID }), annotations[idx].tool == .text { annotations[idx].hasTextBackground = textHasBackground } } label: {
                            Image(systemName: "rectangle.fill").font(.system(size: 11)).frame(width: 22, height: 22)
                                .background(textHasBackground ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(textHasBackground ? .white : .primary)
                        }.buttonStyle(.plain)
                    }
                }
                if selectedTool == .redact {
                    Picker("", selection: $redactStyle) {
                        Text(L("Размытие")).tag(RedactStyle.blur); Text(L("Пикселизация")).tag(RedactStyle.pixelate); Text(L("Заливка")).tag(RedactStyle.solid)
                    }.labelsHidden().frame(width: 120)

                    HStack(spacing: 4) {
                        Button {
                            redactCircular = false
                            if let selID = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == selID }), annotations[idx].tool == .redact {
                                annotations[idx].isCircular = false
                            }
                        } label: {
                            Image(systemName: "rectangle.dashed")
                                .font(.system(size: 11))
                                .frame(width: 24, height: 22)
                                .background(!redactCircular ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(!redactCircular ? .white : .primary)
                        }.buttonStyle(.plain)

                        Button {
                            redactCircular = true
                            if let selID = selectedAnnotationID, let idx = annotations.firstIndex(where: { $0.id == selID }), annotations[idx].tool == .redact {
                                annotations[idx].isCircular = true
                            }
                        } label: {
                            Image(systemName: "circle.dashed")
                                .font(.system(size: 11))
                                .frame(width: 24, height: 22)
                                .background(redactCircular ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(redactCircular ? .white : .primary)
                        }.buttonStyle(.plain)
                    }
                }
                Spacer()
                Button { if !annotations.isEmpty { _ = annotations.removeLast() } } label: { Image(systemName: "arrow.uturn.backward") }.disabled(annotations.isEmpty)
                Button { annotations.removeAll(); counterIndex = 1 } label: { Image(systemName: "trash") }.disabled(annotations.isEmpty)
            }
            .padding(.horizontal, 12).padding(.vertical, 8).background(Color(nsColor: .windowBackgroundColor))
            Divider()
            HStack(spacing: 0) {
                GeometryReader { geo in
                    let preview = previewImage
                    ZStack(alignment: .bottomLeading) {
                        Color(nsColor: .underPageBackgroundColor)
                        ScrollView([.horizontal, .vertical], showsIndicators: canvasZoom > 1.01) {
                            Image(nsImage: preview).resizable().scaledToFit()
                                .frame(
                                    width: max(100, (geo.size.width - 40) * canvasZoom),
                                    height: max(100, (geo.size.height - 40) * canvasZoom)
                                )
                                .padding(20)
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
                                                            if let selID = selectedAnnotationID,
                                                               let selIdx = annotations.firstIndex(where: { $0.id == selID }),
                                                               let corner = hitTestCorner(of: annotations[selIdx], at: s) {
                                                                draggedAnnotationIndex = selIdx
                                                                activeResizeCorner = corner
                                                            } else {
                                                                activeResizeCorner = nil
                                                                draggedAnnotationIndex = hitTestAnnotation(at: s)
                                                                selectedAnnotationID = draggedAnnotationIndex != nil ? annotations[draggedAnnotationIndex!].id : nil
                                                            }
                                                            lastDragNormalized = s
                                                        }
                                                        if let idx = draggedAnnotationIndex, let prev = lastDragNormalized {
                                                            let dx = p.x - prev.x
                                                            let dy = p.y - prev.y
                                                            if let corner = activeResizeCorner {
                                                                resizeAnnotation(at: idx, corner: corner, to: p, dx: dx, dy: dy)
                                                            } else {
                                                                moveAnnotation(at: idx, dx: dx, dy: dy)
                                                            }
                                                            lastDragNormalized = p
                                                        }
                                                        return
                                                    }
                                                    if activeDraft == nil {
                                                        let s = normalizedPoint(val.startLocation, in: imgGeo.size)
                                                        activeDraft = ScreenshotAnnotation(tool: selectedTool, start: s, end: p, points: Array(arrayLiteral: s, p), color: NSColor(selectedColor), lineWidth: lineWidth, text: textInput, fontSize: textFontSize, isBold: textIsBold, isItalic: textIsItalic, hasTextBackground: textHasBackground, fontDesign: textFontDesign, counterValue: counterIndex, redactStyle: redactStyle, isCircular: (selectedTool == .redact ? redactCircular : false))
                                                    } else {
                                                        activeDraft?.end = p
                                                        if selectedTool == .pen { activeDraft?.points.append(p) }
                                                    }
                                                }
                                                .onEnded { _ in
                                                    if selectedTool == .move {
                                                        draggedAnnotationIndex = nil
                                                        activeResizeCorner = nil
                                                        lastDragNormalized = nil
                                                        return
                                                    }
                                                    if var done = activeDraft {
                                                        if done.tool == .redact {
                                                            let w = abs(done.end.x - done.start.x)
                                                            let h = abs(done.end.y - done.start.y)
                                                            if w < 0.008 && h < 0.008 {
                                                                let aspect = max(0.3, workingImage.size.width / max(1, workingImage.size.height))
                                                                let rx: CGFloat = done.isCircular ? 0.016 : 0.045
                                                                let ry: CGFloat = (done.isCircular ? 0.016 : 0.013) * aspect
                                                                let cx = done.start.x
                                                                let cy = done.start.y
                                                                done.start = CGPoint(x: max(0, cx - rx), y: max(0, cy - ry))
                                                                done.end = CGPoint(x: min(1, cx + rx), y: min(1, cy + ry))
                                                            }
                                                        }
                                                        annotations.append(done); selectedAnnotationID = done.id
                                                        if done.tool == .counter { counterIndex += 1 }
                                                        if done.tool == .text { selectedTool = .move }
                                                    }
                                                    activeDraft = nil
                                                }
                                        )
                                }
                            )
                        }
                        HStack(spacing: 6) {
                            Button { canvasZoom = max(0.5, canvasZoom - 0.25) } label: {
                                Image(systemName: "minus").font(.system(size: 11, weight: .bold)).frame(width: 20, height: 20)
                            }.buttonStyle(.plain)
                            Button { canvasZoom = 1.0 } label: {
                                Text("\(Int(canvasZoom * 100))%").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().frame(minWidth: 40)
                            }.buttonStyle(.plain)
                            Button { canvasZoom = min(3.0, canvasZoom + 0.25) } label: {
                                Image(systemName: "plus").font(.system(size: 11, weight: .bold)).frame(width: 20, height: 20)
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThickMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        .padding(14)
                    }.frame(width: geo.size.width, height: geo.size.height)
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("", selection: $inspectorTab) {
                            Text(L("Фон")).tag(0)
                            Text(L("Коррекция")).tag(1)
                        }.pickerStyle(.segmented)
                        if inspectorTab == 0 {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                                ForEach(BackdropPreset.presets) { preset in
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(preset.isClear ? AnyShapeStyle(Color.primary.opacity(0.08)) : AnyShapeStyle(LinearGradient(colors: preset.colors.map { Color(nsColor: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)))
                                        .frame(height: 28)
                                        .overlay(Group { if preset.isClear { Image(systemName: "nosign").font(.caption).foregroundStyle(.secondary) } })
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selectedBackdrop.id == preset.id ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selectedBackdrop.id == preset.id ? 2 : 1))
                                        .onTapGesture { selectedBackdrop = preset }
                                }
                            }
                            Text(L("Сплошной цвет")).font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(Array(solidBackdrops.enumerated()), id: \.offset) { idx, col in
                                    Circle().fill(Color(nsColor: col)).frame(width: 18, height: 18)
                                        .overlay(Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
                                        .onTapGesture { selectedBackdrop = BackdropPreset(id: "solid_\(idx)", colors: Array(arrayLiteral: col), isClear: false) }
                                }
                            }
                            Button { selectedBackdrop = ScreenshotVisionTools.adaptiveBackdrop(for: workingImage) } label: {
                                Label { Text(L("Подстроить под скриншот")) } icon: { Image(systemName: "eyedropper") }.frame(maxWidth: .infinity)
                            }.buttonStyle(.bordered).controlSize(.small)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Внутренние поля")); Spacer(); Text("\(Int(padding)) pt").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $padding, in: 0...80)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Углы")); Spacer(); Text("\(Int(cornerRadius)) pt").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $cornerRadius, in: 0...32)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Рамка")); Spacer(); Text("\(Int(borderWidth)) pt").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $borderWidth, in: 0...6)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Тень")); Spacer(); Text("\(Int(shadowOpacity * 100))%").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $shadowOpacity, in: 0...0.8)
                            }
                        } else {
                            HStack {
                                Button("Auto") { adjustments.contrast = 1.08; adjustments.saturation = 1.12; adjustments.sharpness = 0.25 }.buttonStyle(.bordered).controlSize(.small)
                                Spacer()
                                Button { adjustments = ImageAdjustments() } label: { Text(L("Сбросить всё")).font(.caption).foregroundStyle(.secondary) }.buttonStyle(.plain)
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                                ForEach(PhotoFilterPreset.allCases) { f in
                                    Button { adjustments.filter = f } label: {
                                        Text(LocalizedStringKey(f.rawValue)).font(.caption2).frame(maxWidth: .infinity).padding(.vertical, 5)
                                            .background(adjustments.filter == f ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                            .foregroundStyle(adjustments.filter == f ? .white : .primary)
                                    }.buttonStyle(.plain)
                                }
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Экспозиция")); Spacer(); Text(String(format: "%.2f EV", adjustments.exposure)).foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $adjustments.exposure, in: -1.5...1.5)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Яркость")); Spacer(); Text("\(Int(adjustments.brightness * 100))").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $adjustments.brightness, in: -0.4...0.4)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Контрастность")); Spacer(); Text("\(Int((adjustments.contrast - 1) * 100))").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $adjustments.contrast, in: 0.6...1.5)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Температура")); Spacer(); Text("\(Int(adjustments.temperature)) K").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $adjustments.temperature, in: 3500...9500)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(L("Насыщенность")); Spacer(); Text("\(Int((adjustments.saturation - 1) * 100))").foregroundStyle(.secondary) }.font(.caption)
                                Slider(value: $adjustments.saturation, in: 0...1.8)
                            }
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: "wand.and.stars")
                                    .foregroundStyle(.purple)
                                Text(L("AI-агент редактора"))
                                    .font(.caption.weight(.semibold))
                            }
                            HStack(spacing: 4) {
                                TextField(L("Например: скрой лица, обрежь и переведи…"), text: $agentPrompt)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                    .onSubmit { runScreenshotAgent() }
                                    .disabled(isRunningAgent)

                                Button {
                                    runScreenshotAgent()
                                } label: {
                                    if isRunningAgent {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.up.circle.fill")
                                            .font(.system(size: 16))
                                    }
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(agentPrompt.trimmingCharacters(in: .whitespaces).isEmpty ? .secondary : Color.accentColor)
                                .disabled(isRunningAgent || agentPrompt.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if let status = agentStatusText {
                                Text(status)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        HStack(spacing: 4) {
                            Button {
                                runPrivacyAgent(mode: .all)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "eye.slash.fill")
                                    Text(isDetectingSensitive ? L("Поиск…") : L("Скрыть данные (AI)")).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isDetectingSensitive)

                            Menu {
                                Button(L("Скрыть всё (пароли, почты, лица)")) { runPrivacyAgent(mode: .all) }
                                Divider()
                                Button(L("Только пароли и ключи")) { runPrivacyAgent(mode: .passwordsAndKeys) }
                                Button(L("Только почты, телефоны и IP")) { runPrivacyAgent(mode: .contactsAndIPs) }
                                Button(L("Только имена контактов")) { runPrivacyAgent(mode: .namesOnly) }
                                Button(L("Только лица")) { runPrivacyAgent(mode: .facesOnly) }
                                Divider()
                                Button(L("Пройти повторно (детально)")) { runPrivacyAgent(mode: .deepScan) }
                            } label: {
                                EmptyView()
                            }
                            .menuStyle(.borderedButton)
                            .fixedSize()
                            .disabled(isDetectingSensitive)
                        }
                        HStack(spacing: 6) {
                            Button {
                                runRemoveBackground()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "person.crop.rectangle")
                                    Text(L("Убрать фон")).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isProcessingVision)

                            Button {
                                runAutoCrop()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "viewfinder")
                                    Text(L("Кроп")).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isProcessingVision)
                        }
                        Button {
                            selectedTool = .redact
                            redactStyle = .blur
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "eye.slash")
                                Text(L("Размыть вручную (клик или рамка)"))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(selectedTool == .redact ? .accentColor : nil)
                        Button {
                            Task { @MainActor in
                                let txt = await ScreenshotVisionTools.recognizeText(in: workingImage)
                                if !txt.isEmpty { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(txt, forType: .string); ocrCopied = true }
                            }
                        } label: {
                            HStack { Image(systemName: "text.viewfinder"); Text(L("Распознать текст (OCR)")) }.frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                        if ocrCopied { Text(L("Текст скопирован в буфер")).font(.caption2).foregroundStyle(.green) }
                        Button {
                            isAnalyzingOCR = true
                            Task { @MainActor in
                                defer { isAnalyzingOCR = false }
                                let txt = await ScreenshotVisionTools.recognizeText(in: workingImage)
                                guard !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                    aiOCRResult = L("На скриншоте не найден текст для анализа.")
                                    return
                                }
                                let prompt = "Ты встроенный AI-ассистент в редакторе скриншотов macOS. Тебе передан текст, распознанный со скриншота (OCR). Если текст на иностранном языке — переведи его на русский. Если это ошибка, код или интерфейс — кратко объясни суть и решение."
                                do {
                                    aiOCRResult = try await ai.ask(systemPrompt: prompt, userContent: txt)
                                } catch {
                                    aiOCRResult = "Ошибка AI: \(error.localizedDescription)"
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if isAnalyzingOCR {
                                    ProgressView().controlSize(.small)
                                    Text(L("AI-анализ текста…"))
                                } else {
                                    Image(systemName: "sparkles")
                                    Text(L("AI: Перевод и разбор"))
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isAnalyzingOCR || ai.installedModels.isEmpty)

                        if let ocrAnalysis = aiOCRResult {
                            VStack(alignment: .leading, spacing: 6) {
                                ScrollView {
                                    Text(LocalizedStringKey(ocrAnalysis))
                                        .font(.caption)
                                        .foregroundStyle(.primary.opacity(0.9))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 150)

                                HStack {
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(ocrAnalysis, forType: .string)
                                    } label: {
                                        Label(L("Скопировать"), systemImage: "doc.on.doc")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.plain)

                                    Spacer()

                                    Button(L("Закрыть")) {
                                        aiOCRResult = nil
                                    }
                                    .buttonStyle(.plain)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .padding(8)
                            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        }
                        Divider()
                        HStack { Text(L("Слои")); Text("(\(annotations.count))") }.font(.subheadline.weight(.semibold))
                        ForEach(annotations.reversed()) { ann in
                            let isSel = (ann.id == selectedAnnotationID)
                            HStack {
                                Image(systemName: ann.tool.symbol).font(.caption)
                                Text(ann.tool == .text ? ann.text : ann.tool.rawValue.capitalized).font(.caption).lineLimit(1)
                                Spacer()
                                Button {
                                    if selectedAnnotationID == ann.id { selectedAnnotationID = nil }
                                    annotations.removeAll { $0.id == ann.id }
                                } label: { Image(systemName: "xmark").font(.caption2) }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(isSel ? Color.accentColor.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSel ? Color.accentColor : Color.clear, lineWidth: 1))
                            .contentShape(Rectangle())
                            .onTapGesture { selectedAnnotationID = ann.id; selectedTool = .move }
                        }
                    }.padding(14)
                }.frame(width: 265).background(Color(nsColor: .windowBackgroundColor))
            }
            Divider()
            HStack(spacing: 10) {
                Button { onPin(renderedImage) } label: { Label { Text(L("Закрепить")) } icon: { Image(systemName: "pin") } }
                NativeImageDragButton(
                    fileName: "Edited_\(sourceURL.lastPathComponent)",
                    previewProvider: { previewImage },
                    fullImageProvider: { renderedImage }
                )
                .frame(width: 118, height: 28)
                Spacer()
                Button { ScreenshotEditorController.shared.copyImageToClipboard(renderedImage) } label: { Label { Text(L("Скопировать")) } icon: { Image(systemName: "doc.on.doc") } }
                Button {
                    ScreenshotEditorController.shared.saveImage(renderedImage, to: sourceURL)
                    ScreenshotEditorController.shared.copyImageToClipboard(renderedImage)
                } label: { Label { Text(L("Сохранить")) } icon: { Image(systemName: "square.and.arrow.down") } }
                Button(action: {
                    let finalImg = renderedImage
                    let dstURL = sourceURL
                    onDone()
                    DispatchQueue.global(qos: .userInitiated).async {
                        if let tiff = finalImg.tiffRepresentation,
                           let rep = NSBitmapImageRep(data: tiff),
                           let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: dstURL, options: .atomic)
                        }
                        DispatchQueue.main.async {
                            ScreenshotEditorController.shared.copyImageToClipboard(finalImg)
                        }
                    }
                }) { Text(L("Готово")) }.buttonStyle(.borderedProminent)
            }.padding(.horizontal, 14).padding(.vertical, 10).background(Color(nsColor: .windowBackgroundColor))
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
