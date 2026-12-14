import Foundation
import Combine
import AppKit
@preconcurrency import ScreenCaptureKit
@preconcurrency import AVFoundation
import CoreMedia

enum ScreenCaptureMode: String { case fullScreen, fullScreenCamera, selection, window }
enum ScreenAudioOption: String { case none, systemOnly, systemAndMic }

struct ShareableWindowInfo: Identifiable {
    let id: CGWindowID
    let title: String
    let window: SCWindow
}

private final class WriterState: @unchecked Sendable {
    var writer: AVAssetWriter?
    var videoInput: AVAssetWriterInput?
    var sysInput: AVAssetWriterInput?
    var micInput: AVAssetWriterInput?
    var started = false
    var stopping = false
    var outURL: URL?
    var onDone: (@Sendable (URL?) -> Void)?
}

@MainActor
final class ScreenRecorder: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenRecorder()
    @Published var availableWindows: [ShareableWindowInfo] = []

    private var stream: SCStream?
    private let state = WriterState()
    private let q = DispatchQueue(label: "com.opusiT.MacInfo.sc", qos: .userInitiated)

    func refreshWindows() async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
        let myBid = Bundle.main.bundleIdentifier
        let blocked: Set<String> = ["com.apple.dock", "com.apple.WindowManager", "com.apple.notificationcenterui", "com.apple.controlcenter"]
        availableWindows = content.windows.compactMap { w in
            guard w.isOnScreen, w.windowLayer == 0, w.frame.width >= 120, w.frame.height >= 80,
                  let app = w.owningApplication, app.bundleIdentifier != myBid, !blocked.contains(app.bundleIdentifier), !app.applicationName.isEmpty else { return nil }
            let t = (w.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ShareableWindowInfo(id: w.windowID, title: t.isEmpty ? app.applicationName : "\(app.applicationName) — \(t)", window: w)
        }
    }

    func selectRegion() async -> CGRect? {
        await withCheckedContinuation { cont in
            let win = RegionOverlayWindow { cont.resume(returning: $0) }
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func selectWindowByClick() async -> SCWindow? {
        await refreshWindows()
        let candidates = availableWindows
        guard !candidates.isEmpty else { return nil }
        return await withCheckedContinuation { cont in
            let picker = WindowPickerOverlayWindow(windows: candidates) { cont.resume(returning: $0) }
            picker.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func start(mode: ScreenCaptureMode, audio: ScreenAudioOption, targetWindow: SCWindow? = nil, region: CGRect? = nil, to url: URL, onFinish: @escaping @Sendable (URL?) -> Void) async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let mouseLoc = NSEvent.mouseLocation
            let mainH = NSScreen.screens.first?.frame.height ?? 900
            let cgMouse = CGPoint(x: mouseLoc.x, y: mainH - mouseLoc.y)
            let targetCenter = targetWindow.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? cgMouse
            guard let display = content.displays.first(where: { $0.frame.contains(targetCenter) }) ?? content.displays.first else { return false }
            func align16(_ val: Int, maxVal: Int = 3840) -> Int {
                let clamped = min(maxVal, max(32, val))
                return (clamped / 16) * 16
            }
            let scale = max(1, Int(NSScreen.main?.backingScaleFactor ?? 2))
            let filter: SCContentFilter
            var w = align16(display.width * scale, maxVal: 3840)
            var h = align16(display.height * scale, maxVal: 2160)

            switch mode {
            case .fullScreen, .fullScreenCamera:
                filter = SCContentFilter(display: display, excludingWindows: [])
            case .selection:
                filter = SCContentFilter(display: display, excludingWindows: [])
                if let r = region {
                    w = align16(Int(r.width) * scale, maxVal: 3840)
                    h = align16(Int(r.height) * scale, maxVal: 2160)
                }
            case .window:
                guard let win = targetWindow else { return false }
                let displayBounds = display.frame
                let clamped = win.frame.intersection(displayBounds)
                let rect = clamped.isNull ? displayBounds : clamped
                if let owner = win.owningApplication {
                    filter = SCContentFilter(display: display, including: [owner], exceptingWindows: [])
                } else {
                    filter = SCContentFilter(display: display, excludingWindows: [])
                }
                w = align16(Int(rect.width) * scale, maxVal: 3840)
                h = align16(Int(rect.height) * scale, maxVal: 2160)
            }

            let cfg = SCStreamConfiguration()
            cfg.width = w; cfg.height = h
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.showsCursor = true
            if mode == .selection, let r = region {
                let screenH = NSScreen.main?.frame.height ?? CGFloat(display.height)
                let topY = max(0, screenH - r.origin.y - r.height)
                cfg.sourceRect = CGRect(x: max(0, r.origin.x), y: topY, width: r.width, height: r.height).integral
            } else if mode == .window, let win = targetWindow {
                let displayBounds = display.frame
                let clamped = win.frame.intersection(displayBounds)
                let finalRect = (clamped.isNull ? displayBounds : clamped).integral
                cfg.sourceRect = CGRect(
                    x: max(0, finalRect.origin.x - display.frame.origin.x),
                    y: max(0, finalRect.origin.y - display.frame.origin.y),
                    width: finalRect.width,
                    height: finalRect.height
                ).integral
            }
            cfg.capturesAudio = (audio != .none)
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 48_000; cfg.channelCount = 2
            cfg.captureMicrophone = (audio == .systemAndMic)

            try? FileManager.default.removeItem(at: url)
            let aw = try AVAssetWriter(outputURL: url, fileType: .mov)
            let vSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: w,
                AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: max(4_000_000, w * h * 3),
                    AVVideoExpectedSourceFrameRateKey: 30,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
            let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: vSettings)
            vIn.expectsMediaDataInRealTime = true
            if aw.canAdd(vIn) { aw.add(vIn) }

            var acl = AudioChannelLayout()
            acl.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
            let aclData = Data(bytes: &acl, count: MemoryLayout<AudioChannelLayout>.size)
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVChannelLayoutKey: aclData,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            var sIn: AVAssetWriterInput?
            if audio != .none {
                let s = AVAssetWriterInput(mediaType: .audio, outputSettings: pcmSettings)
                s.expectsMediaDataInRealTime = true
                if aw.canAdd(s) { aw.add(s); sIn = s }
            }
            var mIn: AVAssetWriterInput?
            if audio == .systemAndMic {
                let m = AVAssetWriterInput(mediaType: .audio, outputSettings: pcmSettings)
                m.expectsMediaDataInRealTime = true
                if aw.canAdd(m) { aw.add(m); mIn = m }
            }

            let st = state
            q.sync {
                st.writer = aw; st.videoInput = vIn; st.sysInput = sIn; st.micInput = mIn
                st.started = false; st.stopping = false; st.outURL = url; st.onDone = onFinish
            }

            let sc = SCStream(filter: filter, configuration: cfg, delegate: self)
            try sc.addStreamOutput(self, type: .screen, sampleHandlerQueue: q)
            if audio != .none { try sc.addStreamOutput(self, type: .audio, sampleHandlerQueue: q) }
            if audio == .systemAndMic { try sc.addStreamOutput(self, type: .microphone, sampleHandlerQueue: q) }
            try await sc.startCapture()
            stream = sc
            return true
        } catch {
            print("[ScreenRecorder] error:", error)
            return false
        }
    }


    func captureScreenshot(mode: ScreenCaptureMode, to url: URL) async -> Bool {
        do {
            var region: CGRect? = nil
            var targetWin: SCWindow? = nil
            if mode == .selection {
                region = await selectRegion()
                guard region != nil else { return false }
            } else if mode == .window {
                targetWin = await selectWindowByClick()
                guard targetWin != nil else { return false }
            }

            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { return false }
            let scale = max(1, Int(NSScreen.main?.backingScaleFactor ?? 2))

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.showsCursor = false

            switch mode {
            case .fullScreen, .fullScreenCamera:
                cfg.width = display.width * scale
                cfg.height = display.height * scale
            case .selection:
                guard let r = region else { return false }
                let screenH = NSScreen.main?.frame.height ?? CGFloat(display.height)
                let topY = max(0, screenH - r.origin.y - r.height)
                let rect = CGRect(x: max(0, r.origin.x), y: topY, width: r.width, height: r.height)
                cfg.sourceRect = rect
                cfg.width = max(16, Int(rect.width) * scale)
                cfg.height = max(16, Int(rect.height) * scale)
            case .window:
                guard let win = targetWin else { return false }
                let bounds = CGRect(x: 0, y: 0, width: display.width, height: display.height)
                let clamped = win.frame.intersection(bounds)
                let rect = clamped.isNull ? bounds : clamped
                cfg.sourceRect = rect
                cfg.width = max(16, Int(rect.width) * scale)
                cfg.height = max(16, Int(rect.height) * scale)
            }

            let cgImg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            let rep = NSBitmapImageRep(cgImage: cgImg)
            guard let pngData = rep.representation(using: .png, properties: [:]) else { return false }
            try pngData.write(to: url, options: .atomic)

            let nsImg = NSImage(cgImage: cgImg, size: NSSize(width: cfg.width / scale, height: cfg.height / scale))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([nsImg])
            NSSound(named: "Glass")?.play()
            return true
        } catch {
            print("[ScreenRecorder] screenshot error:", error)
            return false
        }
    }

    func stop() {
        let s = stream; stream = nil
        let st = state; let queue = q
        queue.async { st.stopping = true }
        Task {
            try? await s?.stopCapture()
            queue.async {
                guard let w = st.writer else {
                    let cb = st.onDone; st.onDone = nil
                    DispatchQueue.main.async { cb?(nil) }
                    return
                }
                let u = st.outURL; let cb = st.onDone; st.onDone = nil
                if st.started && w.status == .writing {
                    st.videoInput?.markAsFinished(); st.sysInput?.markAsFinished(); st.micInput?.markAsFinished()
                    nonisolated(unsafe) let writerRef = w
                    w.finishWriting {
                        let valid = (writerRef.status == .completed)
                        DispatchQueue.main.async { cb?(valid ? u : nil) }
                    }
                } else {
                    w.cancelWriting()
                    if let u { try? FileManager.default.removeItem(at: u) }
                    DispatchQueue.main.async { cb?(nil) }
                }
                st.writer = nil; st.videoInput = nil; st.sysInput = nil; st.micInput = nil; st.started = false; st.stopping = false
            }
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid, CMSampleBufferDataIsReady(sb) else { return }
        let st = state
        guard !st.stopping, let w = st.writer else { return }
        if type == .screen {
            guard CMSampleBufferGetImageBuffer(sb) != nil else { return }
            if !st.started {
                let pts = CMSampleBufferGetPresentationTimeStamp(sb)
                guard pts.isValid, w.startWriting() else { return }
                w.startSession(atSourceTime: pts)
                st.started = true
            }
            if w.status == .writing, let v = st.videoInput, v.isReadyForMoreMediaData {
                v.append(sb)
            }
            return
        }
        guard st.started, w.status == .writing else { return }
        if type == .audio, let s = st.sysInput, s.isReadyForMoreMediaData {
            s.append(sb)
        } else if type == .microphone, let m = st.micInput, m.isReadyForMoreMediaData {
            m.append(sb)
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in self?.stop() }
    }
}

@MainActor
private final class RegionOverlayWindow: NSWindow {
    private var cb: ((CGRect?) -> Void)?
    init(cb: @escaping (CGRect?) -> Void) {
        let f = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        super.init(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        self.cb = cb; level = .screenSaver; isOpaque = false
        backgroundColor = NSColor.black.withAlphaComponent(0.25)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = RegionOverlayView(frame: f) { [weak self] r in self?.done(r) }
    }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { done(nil) } }
    private func done(_ r: CGRect?) { let c = cb; cb = nil; orderOut(nil); c?(r) }
}

private final class RegionOverlayView: NSView {
    private var p0: CGPoint?, p1: CGPoint?
    private let onSelect: (CGRect?) -> Void
    init(frame: NSRect, onSelect: @escaping (CGRect?) -> Void) { self.onSelect = onSelect; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with e: NSEvent) { p0 = convert(e.locationInWindow, from: nil); p1 = p0; needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { p1 = convert(e.locationInWindow, from: nil); needsDisplay = true }
    override func mouseUp(with e: NSEvent) {
        guard let a = p0, let b = p1 else { onSelect(nil); return }
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        onSelect(r.width >= 16 && r.height >= 16 ? r : nil)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let a = p0, let b = p1 else { return }
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        NSColor.clear.setFill(); r.fill(using: .copy)
        NSColor.systemBlue.setStroke(); let path = NSBezierPath(rect: r); path.lineWidth = 3; path.stroke()
    }
}

@MainActor
private final class WindowPickerOverlayWindow: NSWindow {
    private var cb: ((SCWindow?) -> Void)?
    init(windows: [ShareableWindowInfo], cb: @escaping (SCWindow?) -> Void) {
        let f = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        super.init(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        self.cb = cb; level = .screenSaver; isOpaque = false
        backgroundColor = NSColor.black.withAlphaComponent(0.18)
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = WindowPickerOverlayView(frame: f, screenHeight: f.height, windows: windows) { [weak self] win in self?.done(win) }
    }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { done(nil) } }
    private func done(_ w: SCWindow?) { let c = cb; cb = nil; orderOut(nil); c?(w) }
}

private final class WindowPickerOverlayView: NSView {
    private let screenHeight: CGFloat
    private let windows: [ShareableWindowInfo]
    private var hovered: ShareableWindowInfo?
    private let onPick: (SCWindow?) -> Void
    private var tracking: NSTrackingArea?

    init(frame: NSRect, screenHeight: CGFloat, windows: [ShareableWindowInfo], onPick: @escaping (SCWindow?) -> Void) {
        self.screenHeight = screenHeight; self.windows = windows; self.onPick = onPick
        super.init(frame: frame)
        hovered = windows.first
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area); tracking = area
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func appKitRect(for scFrame: CGRect) -> CGRect {
        CGRect(x: scFrame.origin.x, y: screenHeight - scFrame.origin.y - scFrame.height, width: scFrame.width, height: scFrame.height)
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let match = windows.first { appKitRect(for: $0.window.frame).contains(pt) }
        if match?.id != hovered?.id { hovered = match; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let match = windows.first { appKitRect(for: $0.window.frame).contains(pt) } ?? hovered
        onPick(match?.window)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let target = hovered else { return }
        let rect = appKitRect(for: target.window.frame)
        NSColor.systemBlue.withAlphaComponent(0.14).setFill(); rect.fill()
        NSColor.systemBlue.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 1.5, dy: 1.5)); border.lineWidth = 3; border.stroke()

        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white]
        let label = NSAttributedString(string: "  \(target.title)  ", attributes: attrs)
        let sz = label.size()
        let badge = CGRect(x: rect.minX + 10, y: max(12, rect.maxY - sz.height - 14), width: sz.width + 8, height: sz.height + 6)
        NSColor.systemBlue.setFill(); NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
        label.draw(at: CGPoint(x: badge.minX + 4, y: badge.minY + 3))
    }
}
