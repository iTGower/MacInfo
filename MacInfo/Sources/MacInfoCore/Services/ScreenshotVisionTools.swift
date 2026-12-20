import Foundation
import AppKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
enum AnnotationTool: String, CaseIterable, Identifiable {
    case move, rectangle, ellipse, arrow, line, pen, text, counter, redact
    var id: Self { self }
    var symbol: String {
        switch self {
        case .move: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .pen: return "pencil.tip"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .redact: return "eye.slash"
        }
    }
}
enum RedactStyle: String, CaseIterable, Identifiable {
    case blur, pixelate, solid
    var id: Self { self }
}
enum PhotoFilterPreset: String, CaseIterable, Identifiable {
    case none = "Нет"
    case vivid = "Насыщенный"
    case warm = "Тёплый"
    case cool = "Холодный"
    case mono = "Моно"
    case noir = "Нуар"
    case sepia = "Сепия"
    case chrome = "Chrome"
    var id: Self { self }
}
struct ImageAdjustments: Equatable {
    var filter: PhotoFilterPreset = .none
    var exposure: Double = 0.0      // -2 ... 2
    var brightness: Double = 0.0    // -0.5 ... 0.5
    var contrast: Double = 1.0      // 0.5 ... 1.5
    var saturation: Double = 1.0    // 0.0 ... 2.0
    var temperature: Double = 6500  // 3000 ... 10000
    var sharpness: Double = 0.0     // 0.0 ... 2.0
    var isDefault: Bool {
        filter == .none && abs(exposure) < 0.01 && abs(brightness) < 0.01 && abs(contrast - 1.0) < 0.01 && abs(saturation - 1.0) < 0.01 && abs(temperature - 6500) < 50 && sharpness < 0.01
    }
}
struct ScreenshotAnnotation: Identifiable {
    let id = UUID()
    var tool: AnnotationTool
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var color: NSColor
    var lineWidth: CGFloat
    var text: String = ""
    var fontSize: CGFloat = 24
    var isBold: Bool = true
    var isItalic: Bool = false
    var hasTextBackground: Bool = false
    var fontDesign: String = "default"
    var counterValue: Int = 1
    var redactStyle: RedactStyle = .blur
    var isCircular: Bool = false
}
struct BackdropPreset: Identifiable, Equatable {
    let id: String
    let colors: [NSColor]
    let isClear: Bool
    static let presets: [BackdropPreset] = [
        BackdropPreset(id: "none", colors: [.clear], isClear: true),
        BackdropPreset(id: "ocean", colors: [NSColor(calibratedRed: 0.14, green: 0.45, blue: 0.92, alpha: 1), NSColor(calibratedRed: 0.42, green: 0.18, blue: 0.85, alpha: 1)], isClear: false),
        BackdropPreset(id: "sunset", colors: [NSColor(calibratedRed: 0.96, green: 0.36, blue: 0.42, alpha: 1), NSColor(calibratedRed: 0.98, green: 0.68, blue: 0.25, alpha: 1)], isClear: false),
        BackdropPreset(id: "mint", colors: [NSColor(calibratedRed: 0.08, green: 0.72, blue: 0.65, alpha: 1), NSColor(calibratedRed: 0.16, green: 0.46, blue: 0.88, alpha: 1)], isClear: false),
        BackdropPreset(id: "aurora", colors: [NSColor(calibratedRed: 0.22, green: 0.82, blue: 0.56, alpha: 1), NSColor(calibratedRed: 0.48, green: 0.28, blue: 0.92, alpha: 1)], isClear: false),
        BackdropPreset(id: "midnight", colors: [NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.19, alpha: 1), NSColor(calibratedRed: 0.24, green: 0.29, blue: 0.42, alpha: 1)], isClear: false),
        BackdropPreset(id: "rose", colors: [NSColor(calibratedRed: 0.85, green: 0.22, blue: 0.58, alpha: 1), NSColor(calibratedRed: 0.36, green: 0.22, blue: 0.78, alpha: 1)], isClear: false),
        BackdropPreset(id: "light", colors: [NSColor(calibratedWhite: 0.94, alpha: 1), NSColor(calibratedWhite: 0.86, alpha: 1)], isClear: false)
    ]
}
enum ScreenshotVisionTools {
    private static let sharedCIContext = CIContext()
    static func adaptiveBackdrop(for image: NSImage) -> BackdropPreset {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return BackdropPreset.presets[1] }
        let ci = CIImage(cgImage: cg)
        let f1 = CIFilter.areaAverage(); f1.inputImage = ci; f1.extent = CGRect(x: 0, y: 0, width: ci.extent.width * 0.5, height: ci.extent.height)
        let f2 = CIFilter.areaAverage(); f2.inputImage = ci; f2.extent = CGRect(x: ci.extent.width * 0.5, y: 0, width: ci.extent.width * 0.5, height: ci.extent.height)
        func sampleColor(_ out: CIImage?) -> NSColor {
            guard let out else { return .systemBlue }
            var rgba = [UInt8](repeating: 0, count: 4)
            sharedCIContext.render(out, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return NSColor(calibratedRed: CGFloat(rgba[0]) / 255.0, green: CGFloat(rgba[1]) / 255.0, blue: CGFloat(rgba[2]) / 255.0, alpha: 1.0)
        }
        return BackdropPreset(id: "adaptive", colors: [sampleColor(f1.outputImage), sampleColor(f2.outputImage)], isClear: false)
    }
    static func transformImage(_ image: NSImage, rotateDegrees: CGFloat = 0, flipH: Bool = false, flipV: Bool = false) -> NSImage {
        let src = image.size
        let swap = abs(Int(rotateDegrees)) % 180 == 90
        let dst = swap ? NSSize(width: src.height, height: src.width) : src
        let out = NSImage(size: dst)
        out.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.translateBy(x: dst.width * 0.5, y: dst.height * 0.5)
            if rotateDegrees != 0 { ctx.rotate(by: -rotateDegrees * .pi / 180.0) }
            ctx.scaleBy(x: flipH ? -1 : 1, y: flipV ? -1 : 1)
            image.draw(in: CGRect(x: -src.width * 0.5, y: -src.height * 0.5, width: src.width, height: src.height))
        }
        out.unlockFocus()
        return out
    }
    static func applyAdjustments(to image: NSImage, adj: ImageAdjustments) -> NSImage {
        guard !adj.isDefault, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        var current = CIImage(cgImage: cg)
        if abs(adj.exposure) >= 0.01 {
            let f = CIFilter.exposureAdjust(); f.inputImage = current; f.ev = Float(adj.exposure)
            if let o = f.outputImage { current = o }
        }
        let colorCtrl = CIFilter.colorControls()
        colorCtrl.inputImage = current
        colorCtrl.brightness = Float(adj.brightness)
        colorCtrl.contrast = Float(adj.contrast)
        colorCtrl.saturation = Float(adj.saturation)
        if let o = colorCtrl.outputImage { current = o }
        if abs(adj.temperature - 6500) >= 50 {
            let temp = CIFilter.temperatureAndTint()
            temp.inputImage = current
            temp.neutral = CIVector(x: 6500, y: 0)
            temp.targetNeutral = CIVector(x: CGFloat(adj.temperature), y: 0)
            if let o = temp.outputImage { current = o }
        }
        if adj.sharpness >= 0.01 {
            let sh = CIFilter.sharpenLuminance(); sh.inputImage = current; sh.sharpness = Float(adj.sharpness)
            if let o = sh.outputImage { current = o }
        }
        let filterName: String? = {
            switch adj.filter {
            case .none: return nil
            case .vivid: return "CIPhotoEffectChrome"
            case .warm: return "CIPhotoEffectTransfer"
            case .cool: return "CIPhotoEffectProcess"
            case .mono: return "CIPhotoEffectMono"
            case .noir: return "CIPhotoEffectNoir"
            case .sepia: return "CISepiaTone"
            case .chrome: return "CIPhotoEffectInstant"
            }
        }()
        if let filterName, let f = CIFilter(name: filterName) {
            f.setValue(current, forKey: kCIInputImageKey)
            if let o = f.outputImage { current = o }
        }
        guard let outCG = sharedCIContext.createCGImage(current, from: CIImage(cgImage: cg).extent) else { return image }
        return NSImage(cgImage: outCG, size: image.size)
    }
    static func recognizeText(in image: NSImage) async -> String {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "" }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate; req.usesLanguageCorrection = true
                req.recognitionLanguages = ["ru-RU", "en-US", "de-DE", "es-ES", "zh-Hans"]
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([req])
                cont.resume(returning: (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
            }
        }
    }
    @MainActor
    static func detectContactNameRects(in image: NSImage) async -> [CGRect] {
        guard !LocalAIService.shared.installedModels.isEmpty,
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }

        let items: [(text: String, rect: CGRect)] = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = false
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([req])
                let list = (req.results ?? []).compactMap { obs -> (String, CGRect)? in
                    guard let s = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                          s.count >= 2, s.count <= 45 else { return nil }
                    let b = obs.boundingBox
                    let r = CGRect(x: b.minX, y: 1.0 - b.maxY, width: b.width, height: b.height).insetBy(dx: -0.005, dy: -0.004)
                    return (s, r)
                }
                cont.resume(returning: list)
            }
        }
        guard !items.isEmpty else { return [] }

        let numbered = items.enumerated().map { "\($0.offset): \($0.element.text)" }.joined(separator: "\n")
        let sys = "You find personal names and contact names in OCR lines. Reply ONLY with comma-separated line numbers that contain a person's name or nickname (e.g. 0,3,5), or NONE."
        guard let reply = try? await LocalAIService.shared.ask(systemPrompt: sys, userContent: numbered) else { return [] }

        let indices = reply
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { Int($0) }
            .filter { $0 >= 0 && $0 < items.count }

        return Set(indices).map { items[$0].rect }
    }

    enum SensitiveDetectionMode {
        case all
        case passwordsAndKeys
        case contactsAndIPs
        case facesOnly
        case namesOnly
        case deepScan
    }

    struct SensitiveRegion {
        let rect: CGRect
        let isCircular: Bool
    }

    static func detectSensitiveNormalizedRects(in image: NSImage, mode: SensitiveDetectionMode = .all) async -> [CGRect] {
        await detectSensitiveRegions(in: image, mode: mode).map(\.rect)
    }

    static func detectSensitiveRegions(in image: NSImage, mode: SensitiveDetectionMode = .all) async -> [SensitiveRegion] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var regions: [SensitiveRegion] = []
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])

                if mode == .all || mode == .facesOnly || mode == .deepScan {
                    var faceRects: [CGRect] = []
                    let faceReq1 = VNDetectFaceRectanglesRequest()
                    try? handler.perform([faceReq1])
                    for face in (faceReq1.results ?? []) {
                        let b = face.boundingBox
                        faceRects.append(CGRect(x: b.minX, y: 1.0 - b.maxY, width: b.width, height: b.height).insetBy(dx: -0.008, dy: -0.008))
                    }
                    // Второй проход: тайловое 3.5x сканирование сеткой 3x3 с перекрытием для мелких аватарок (24-45 px)
                    let cols = (mode == .deepScan) ? 4 : 3
                    let rows = (mode == .deepScan) ? 4 : 3
                    let overlap: CGFloat = 0.08
                    let imgW = CGFloat(cg.width)
                    let imgH = CGFloat(cg.height)
                    for row in 0..<rows {
                        for col in 0..<cols {
                            let nx0 = max(0.0, CGFloat(col) / CGFloat(cols) - (col > 0 ? overlap : 0.0))
                            let ny0 = max(0.0, CGFloat(row) / CGFloat(rows) - (row > 0 ? overlap : 0.0))
                            let nx1 = min(1.0, CGFloat(col + 1) / CGFloat(cols) + (col < cols - 1 ? overlap : 0.0))
                            let ny1 = min(1.0, CGFloat(row + 1) / CGFloat(rows) + (row < rows - 1 ? overlap : 0.0))
                            let nw = nx1 - nx0
                            let nh = ny1 - ny0
                            let cropPx = CGRect(x: nx0 * imgW, y: ny0 * imgH, width: nw * imgW, height: nh * imgH)
                            guard let tileCG = cg.cropping(to: cropPx),
                                  let upTile = upscaledCGImage(tileCG, scale: (mode == .deepScan) ? 4.5 : 3.5) else { continue }
                            let tileHandler = VNImageRequestHandler(cgImage: upTile, options: [:])
                            let tileReq = VNDetectFaceRectanglesRequest()
                            try? tileHandler.perform([tileReq])
                            for face in (tileReq.results ?? []) {
                                let b = face.boundingBox
                                let topLeftX = nx0 + b.minX * nw
                                let topLeftY = ny0 + (1.0 - b.maxY) * nh
                                let r = CGRect(x: topLeftX, y: topLeftY, width: b.width * nw, height: b.height * nh).insetBy(dx: -0.006, dy: -0.006)
                                let isDup = faceRects.contains { existing in
                                    let inter = existing.intersection(r)
                                    guard !inter.isNull else { return false }
                                    let interArea = inter.width * inter.height
                                    let minArea = min(existing.width * existing.height, r.width * r.height)
                                    return minArea > 0 && (interArea / minArea) > 0.30
                                }
                                if !isDup { faceRects.append(r) }
                            }
                        }
                    }
                    for f in faceRects {
                        let padW = f.width * 0.14
                        let padH = f.height * 0.14
                        let expanded = f.insetBy(dx: -padW, dy: -padH).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                        regions.append(SensitiveRegion(rect: expanded, isCircular: true))
                    }
                }

                if mode != .facesOnly {
                    let textReq = VNRecognizeTextRequest()
                    textReq.recognitionLevel = .accurate
                    textReq.usesLanguageCorrection = false
                    textReq.recognitionLanguages = ["en-US", "ru-RU"]
                    try? handler.perform([textReq])

                    let observations = textReq.results ?? []
                    var redactNextLine = false

                    for obs in observations {
                        guard let cand = obs.topCandidates(1).first else { continue }
                        let str = cand.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        let b = obs.boundingBox
                        let normRect = CGRect(x: b.minX, y: 1.0 - b.maxY, width: b.width, height: b.height).insetBy(dx: -0.005, dy: -0.004)

                        if redactNextLine {
                            redactNextLine = false
                            if !str.isEmpty {
                                regions.append(SensitiveRegion(rect: normRect, isCircular: false))
                                continue
                            }
                        }

                        if isPasswordLabelOnly(str) && (mode == .all || mode == .passwordsAndKeys) {
                            redactNextLine = true
                            continue
                        }



                        if containsSensitivePattern(str, mode: mode) {
                            regions.append(SensitiveRegion(rect: normRect, isCircular: false))
                        }
                    }
                }
                cont.resume(returning: regions)
            }
        }
    }

    private static func isPasswordLabelOnly(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :：="))
        let labels = ["password", "passwd", "pass", "secret", "api key", "apikey", "access token", "token", "private key", "пароль", "секретный ключ", "токен"]
        return labels.contains(lower)
    }

    private static func containsSensitivePattern(_ text: String, mode: SensitiveDetectionMode) -> Bool {
        let contactPatterns = [
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#,
            #"\b(?:\d[ -]*?){13,19}\b"#,
            #"(?:(?:\+|8)[\s.-]?\(?\d{3}\)?[\s.-]?\d{3}[\s.-]?\d{2}[\s.-]?\d{2}|\+?\d[\d\s().-]{8,}\d)"#
        ]
        let secretPatterns = [
            #"(?:sk-[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|eyJ[A-Za-z0-9_-]{10,}|xox[baprs]-[A-Za-z0-9-]{10,})"#,
            #"(?i)(?:password|passwd|pwd|secret|token|api[_-]?key|auth|bearer|пароль|токен)\s*[:=]\s*\S{3,}"#,
            #"[•●*]{5,}"#
        ]

        var activePatterns: [String] = []
        if mode == .all || mode == .contactsAndIPs { activePatterns.append(contentsOf: contactPatterns) }
        if mode == .all || mode == .passwordsAndKeys { activePatterns.append(contentsOf: secretPatterns) }

        for pat in activePatterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                return true
            }
        }
        return false
    }
    private static func upscaledCGImage(_ cg: CGImage, scale: CGFloat) -> CGImage? {
        let w = Int(CGFloat(cg.width) * scale)
        let h = Int(CGFloat(cg.height) * scale)
        guard w > 0, h > 0, w <= 8192, h <= 8192 else { return nil }
        let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return sharedCIContext.createCGImage(ci, from: CGRect(x: 0, y: 0, width: w, height: h))
    }

    static func removeBackground(from image: NSImage) async -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                if #available(macOS 14.0, *) {
                    let req = VNGenerateForegroundInstanceMaskRequest()
                    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                    do {
                        try handler.perform([req])
                        if let obs = req.results?.first {
                            let maskedBuffer = try obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: false)
                            let ciOut = CIImage(cvPixelBuffer: maskedBuffer)
                            if let outCG = sharedCIContext.createCGImage(ciOut, from: ciOut.extent) {
                                cont.resume(returning: NSImage(cgImage: outCG, size: image.size))
                                return
                            }
                        }
                    } catch {}
                }
                cont.resume(returning: nil)
            }
        }
    }

    static func autoCropWindow(from image: NSImage) async -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNDetectRectanglesRequest()
                req.minimumAspectRatio = 0.25
                req.maximumAspectRatio = 4.0
                req.minimumSize = 0.25
                req.maximumObservations = 5
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([req])

                let candidates = (req.results ?? []).filter { $0.boundingBox.width * $0.boundingBox.height < 0.94 }
                guard let best = candidates.max(by: { ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height) }) else {
                    cont.resume(returning: nil)
                    return
                }
                let b = best.boundingBox
                let w = CGFloat(cg.width)
                let h = CGFloat(cg.height)
                let cropRect = CGRect(
                    x: max(0, b.minX * w - 4),
                    y: max(0, (1.0 - b.maxY) * h - 4),
                    width: min(w, b.width * w + 8),
                    height: min(h, b.height * h + 8)
                )
                if let cropped = cg.cropping(to: cropRect) {
                    cont.resume(returning: NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height)))
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    static func downscaled(_ image: NSImage, maxDimension: CGFloat) -> NSImage {
        let s = image.size
        let longest = max(s.width, s.height)
        guard longest > maxDimension, maxDimension > 100 else { return image }
        let scale = maxDimension / longest
        let dst = NSSize(width: round(s.width * scale), height: round(s.height * scale))
        let out = NSImage(size: dst)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .medium
        image.draw(in: CGRect(origin: .zero, size: dst), from: .zero, operation: .copy, fraction: 1.0)
        out.unlockFocus()
        return out
    }
    static func renderComposite(baseImage: NSImage, referenceWidth: CGFloat = 1400, adjustments: ImageAdjustments = ImageAdjustments(), annotations: [ScreenshotAnnotation], selectedID: UUID? = nil, backdrop: BackdropPreset, padding: CGFloat, cornerRadius: CGFloat, borderWidth: CGFloat, shadowOpacity: Double = 0.35) -> NSImage {
        let adjusted = applyAdjustments(to: baseImage, adj: adjustments)
        let srcSize = adjusted.size
        guard srcSize.width > 1, srcSize.height > 1 else { return adjusted }
        let sf = max(0.5, srcSize.width / max(400, referenceWidth))
        let scaledPad = padding * sf
        let scaledCorner = cornerRadius * sf
        let scaledBorder = borderWidth * sf
        let pad = backdrop.isClear ? 0 : scaledPad
        let outSize = NSSize(width: srcSize.width + pad * 2, height: srcSize.height + pad * 2)
        let annotatedBase = applyAnnotations(to: adjusted, annotations: annotations, selectedID: selectedID, scaleFactor: sf)
        let result = NSImage(size: outSize)
        result.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            let fullRect = CGRect(origin: .zero, size: outSize)
            if !backdrop.isClear {
                if backdrop.colors.count >= 2, let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: backdrop.colors.map { $0.cgColor } as CFArray, locations: [0.0, 1.0]) {
                    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: outSize.height), end: CGPoint(x: outSize.width, y: 0), options: [])
                } else if let c = backdrop.colors.first { c.setFill(); fullRect.fill() }
            }
            let imgRect = CGRect(x: pad, y: pad, width: srcSize.width, height: srcSize.height)
            ctx.saveGState()
            if !backdrop.isClear && shadowOpacity > 0.01 {
                ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(shadowOpacity).cgColor)
            }
            NSBezierPath(roundedRect: imgRect, xRadius: scaledCorner, yRadius: scaledCorner).addClip()
            annotatedBase.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            ctx.restoreGState()
            if scaledBorder > 0 {
                let borderPath = NSBezierPath(roundedRect: imgRect.insetBy(dx: scaledBorder * 0.5, dy: scaledBorder * 0.5), xRadius: scaledCorner, yRadius: scaledCorner)
                borderPath.lineWidth = scaledBorder; NSColor.white.withAlphaComponent(0.65).setStroke(); borderPath.stroke()
            }
        }
        result.unlockFocus()
        return result
    }
    private static func circularMask(in rect: CGRect) -> CIImage? {
        guard rect.width > 2, rect.height > 2 else { return nil }
        let grad = CIFilter.radialGradient()
        grad.center = CGPoint(x: rect.width * 0.5, y: rect.height * 0.5)
        grad.radius0 = Float(min(rect.width, rect.height) * 0.36)
        grad.radius1 = Float(min(rect.width, rect.height) * 0.50)
        grad.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        grad.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let unitCircle = grad.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: rect.width, height: rect.height)) else { return nil }
        let sx = rect.width / min(rect.width, rect.height)
        let sy = rect.height / min(rect.width, rect.height)
        return unitCircle
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .cropped(to: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    private static func applyAnnotations(to image: NSImage, annotations: [ScreenshotAnnotation], selectedID: UUID?, scaleFactor sf: CGFloat) -> NSImage {
        let size = image.size
        var working = image
        let redacts = annotations.filter { $0.tool == .redact }
        if !redacts.isEmpty, let cg = working.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let ciBase = CIImage(cgImage: cg)
            var composited = ciBase
            for item in redacts {
                let normRect = CGRect(x: min(item.start.x, item.end.x), y: min(item.start.y, item.end.y), width: abs(item.end.x - item.start.x), height: abs(item.end.y - item.start.y))
                guard normRect.width > 0.002, normRect.height > 0.002 else { continue }
                let pxRect = CGRect(x: normRect.minX * ciBase.extent.width, y: (1.0 - normRect.maxY) * ciBase.extent.height, width: normRect.width * ciBase.extent.width, height: normRect.height * ciBase.extent.height).intersection(ciBase.extent)
                var filteredPatch: CIImage?
                if item.redactStyle == .blur {
                    let blur = CIFilter.gaussianBlur(); blur.inputImage = ciBase.clampedToExtent(); blur.radius = 14
                    filteredPatch = blur.outputImage?.cropped(to: pxRect)
                } else if item.redactStyle == .pixelate {
                    let pix = CIFilter.pixellate(); pix.inputImage = ciBase.clampedToExtent(); pix.scale = max(14, Float(min(pxRect.width, pxRect.height) * 0.25))
                    filteredPatch = pix.outputImage?.cropped(to: pxRect)
                }
                if let patch = filteredPatch {
                    if item.isCircular, let ovalMask = circularMask(in: pxRect) {
                        let blend = CIFilter.blendWithMask()
                        blend.inputImage = patch
                        blend.backgroundImage = composited
                        blend.maskImage = ovalMask
                        if let maskedOut = blend.outputImage?.cropped(to: ciBase.extent) {
                            composited = maskedOut
                        }
                    } else {
                        composited = patch.composited(over: composited)
                    }
                }
            }
            if let outCG = sharedCIContext.createCGImage(composited, from: ciBase.extent) { working = NSImage(cgImage: outCG, size: size) }
        }
        let out = NSImage(size: size)
        out.lockFocus()
        working.draw(in: CGRect(origin: .zero, size: size))
        for item in annotations {
            let p1 = CGPoint(x: item.start.x * size.width, y: (1.0 - item.start.y) * size.height)
            let p2 = CGPoint(x: item.end.x * size.width, y: (1.0 - item.end.y) * size.height)
            let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            item.color.setStroke(); item.color.setFill()
            switch item.tool {
            case .move: break
            case .redact: if item.redactStyle == .solid { NSColor.black.setFill(); (item.isCircular ? NSBezierPath(ovalIn: rect) : NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)).fill() }
            case .rectangle: let p = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4); p.lineWidth = item.lineWidth * sf; p.stroke()
            case .ellipse: let p = NSBezierPath(ovalIn: rect); p.lineWidth = item.lineWidth * sf; p.stroke()
            case .line: let p = NSBezierPath(); p.lineWidth = item.lineWidth * sf; p.lineCapStyle = .round; p.move(to: p1); p.line(to: p2); p.stroke()
            case .arrow: drawArrow(from: p1, to: p2, lineWidth: item.lineWidth * sf)
            case .pen:
                guard item.points.count > 1 else { break }
                let p = NSBezierPath(); p.lineWidth = item.lineWidth * sf; p.lineCapStyle = .round; p.lineJoinStyle = .round
                p.move(to: CGPoint(x: item.points[0].x * size.width, y: (1.0 - item.points[0].y) * size.height))
                for pt in item.points.dropFirst() { p.line(to: CGPoint(x: pt.x * size.width, y: (1.0 - pt.y) * size.height)) }
                p.stroke()
            case .text:
                let str = item.text.isEmpty ? "Text" : item.text
                let weight: NSFont.Weight = item.isBold ? .bold : .regular
                var font = NSFont.systemFont(ofSize: max(12, item.fontSize * sf), weight: weight)
                if item.fontDesign == "mono" {
                    font = NSFont.monospacedSystemFont(ofSize: max(12, item.fontSize * sf), weight: weight)
                } else if item.fontDesign == "serif", let desc = font.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: desc, size: font.pointSize) {
                    font = f
                } else if item.fontDesign == "rounded", let desc = font.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: desc, size: font.pointSize) {
                    font = f
                }
                if item.isItalic {
                    let desc = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
                    if let f = NSFont(descriptor: desc, size: font.pointSize) { font = f }
                }
                let fgColor: NSColor = item.hasTextBackground ? .white : item.color
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fgColor]
                let tSize = (str as NSString).size(withAttributes: attrs)
                let textOrigin = CGPoint(x: p1.x, y: p1.y - tSize.height)
                if item.hasTextBackground {
                    let bgRect = CGRect(x: textOrigin.x - 8 * sf, y: textOrigin.y - 4 * sf, width: tSize.width + 16 * sf, height: tSize.height + 8 * sf)
                    item.color.setFill()
                    NSBezierPath(roundedRect: bgRect, xRadius: 6, yRadius: 6).fill()
                }
                (str as NSString).draw(at: textOrigin, withAttributes: attrs)
            case .counter:
                let r: CGFloat = max(16, item.lineWidth * 4.5) * sf
                NSBezierPath(ovalIn: CGRect(x: p1.x - r, y: p1.y - r, width: r * 2, height: r * 2)).fill()
                let num = "\(item.counterValue)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: r * 1.1, weight: .bold), .foregroundColor: NSColor.white]
                let tSize = num.size(withAttributes: attrs)
                num.draw(at: CGPoint(x: p1.x - tSize.width * 0.5, y: p1.y - tSize.height * 0.5), withAttributes: attrs)
            }
            if item.id == selectedID {
                var selRect = rect.insetBy(dx: -6, dy: -6)
                if item.tool == .text {
                    let str = item.text.isEmpty ? "Text" : item.text
                    let font = NSFont.systemFont(ofSize: max(12, item.fontSize * sf), weight: item.isBold ? .bold : .regular)
                    let tSize = (str as NSString).size(withAttributes: [.font: font])
                    selRect = CGRect(x: p1.x - 10, y: p1.y - tSize.height - 6, width: tSize.width + 20, height: tSize.height + 12)
                } else if item.tool == .counter {
                    let r: CGFloat = max(16, item.lineWidth * 4.5) + 6
                    selRect = CGRect(x: p1.x - r, y: p1.y - r, width: r * 2, height: r * 2)
                }
                NSColor.systemBlue.setStroke()
                let box = NSBezierPath(roundedRect: selRect, xRadius: 5, yRadius: 5)
                box.lineWidth = 2.0
                box.stroke()
                let corners = [
                    CGPoint(x: selRect.minX, y: selRect.minY),
                    CGPoint(x: selRect.maxX, y: selRect.minY),
                    CGPoint(x: selRect.minX, y: selRect.maxY),
                    CGPoint(x: selRect.maxX, y: selRect.maxY)
                ]
                for c in corners {
                    let dot = CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)
                    NSColor.white.setFill(); NSBezierPath(ovalIn: dot).fill()
                    NSColor.systemBlue.setStroke(); let dp = NSBezierPath(ovalIn: dot); dp.lineWidth = 1.5; dp.stroke()
                }
            }
        }
        out.unlockFocus()
        return out
    }
    private static func drawArrow(from p1: CGPoint, to p2: CGPoint, lineWidth: CGFloat) {
        let p = NSBezierPath(); p.lineWidth = lineWidth; p.lineCapStyle = .round; p.move(to: p1); p.line(to: p2); p.stroke()
        let angle = atan2(p2.y - p1.y, p2.x - p1.x); let headLen = max(14, lineWidth * 4); let spread: CGFloat = .pi / 6
        let head = NSBezierPath(); head.move(to: p2)
        head.line(to: CGPoint(x: p2.x - headLen * cos(angle - spread), y: p2.y - headLen * sin(angle - spread)))
        head.line(to: CGPoint(x: p2.x - headLen * cos(angle + spread), y: p2.y - headLen * sin(angle + spread)))
        head.close(); head.fill()
    }
}
