import Foundation
import AppKit
@preconcurrency import AVFoundation
import CoreVideo

@MainActor
final class CameraOverlayController {
    static let shared = CameraOverlayController()

    private var window: CameraBubbleWindow?
    private var session: AVCaptureSession?
    private var outputDelegate: CameraFrameRelay?
    private var isCircle = true

    static func allVideoDevices() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external]
        if #available(macOS 14.0, *) {
            types.append(.continuityCamera)
        }
        var pool = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: .unspecified
        ).devices

        let legacySel = NSSelectorFromString("devicesWithMediaType:")
        if AVCaptureDevice.responds(to: legacySel),
           let res = AVCaptureDevice.perform(legacySel, with: AVMediaType.video)?.takeUnretainedValue() as? [AVCaptureDevice] {
            for dev in res where !pool.contains(where: { $0.uniqueID == dev.uniqueID }) {
                pool.append(dev)
            }
        }

        if let def = AVCaptureDevice.default(for: .video),
           !pool.contains(where: { $0.uniqueID == def.uniqueID }) {
            pool.append(def)
        }

        let sorted = pool.sorted { a, b in
            let aVirt = a.localizedName.lowercased().contains("virtual") || a.localizedName.lowercased().contains("obs")
            let bVirt = b.localizedName.lowercased().contains("virtual") || b.localizedName.lowercased().contains("obs")
            return !aVirt && bVirt
        }
        return sorted
    }

    static func preferredVideoDevice() -> AVCaptureDevice? {
        allVideoDevices().first
    }

    func show() {
        hide()

        let size: CGFloat = 190
        let screenFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(x: screenFrame.maxX - size - 24, y: screenFrame.minY + 24)
        let rect = CGRect(origin: origin, size: CGSize(width: size, height: size))

        let bubble = CameraBubbleWindow(contentRect: rect, isCircle: isCircle) { [weak self] newCircle in
            self?.isCircle = newCircle
        }
        bubble.orderFrontRegardless()
        self.window = bubble

        Task { @MainActor [weak self] in
            guard let self else { return }
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            self.startCapture(into: bubble)
        }
    }

    private func startCapture(into bubble: CameraBubbleWindow) {
        for device in Self.allVideoDevices() {
            guard let input = try? AVCaptureDeviceInput(device: device) else { continue }
            let capSession = AVCaptureSession()
            capSession.beginConfiguration()

            guard capSession.canAddInput(input) else {
                capSession.commitConfiguration()
                continue
            }
            capSession.addInput(input)

            let videoOut = AVCaptureVideoDataOutput()
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOut.alwaysDiscardsLateVideoFrames = true

            let relay = CameraFrameRelay { [weak self] cgImage in
                Task { @MainActor [weak self] in
                    self?.window?.updateFrame(cgImage)
                }
            }
            let queue = DispatchQueue(label: "com.opusiT.MacInfo.camPip", qos: .userInteractive)
            videoOut.setSampleBufferDelegate(relay, queue: queue)

            if capSession.canAddOutput(videoOut) {
                capSession.addOutput(videoOut)
            }
            capSession.commitConfiguration()

            self.session = capSession
            self.outputDelegate = relay

            Task.detached(priority: .userInitiated) {
                capSession.startRunning()
            }
            return
        }
    }

    func hide() {
        let activeSession = session
        session = nil
        outputDelegate = nil
        window?.orderOut(nil)
        window = nil
        if let activeSession {
            Task.detached(priority: .userInitiated) {
                activeSession.stopRunning()
            }
        }
    }
}

private final class CameraFrameRelay: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let onFrame: @Sendable (CGImage) -> Void
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    init(onFrame: @escaping @Sendable (CGImage) -> Void) {
        self.onFrame = onFrame
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        if let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) {
            onFrame(cgImage)
        }
    }
}

private final class CameraBubbleWindow: NSWindow {
    private let containerView: CameraBubbleView

    init(contentRect: CGRect, isCircle: Bool, onToggleShape: @escaping (Bool) -> Void) {
        self.containerView = CameraBubbleView(frame: CGRect(origin: .zero, size: contentRect.size), isCircle: isCircle, onToggleShape: onToggleShape)
        super.init(contentRect: contentRect, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        contentView = containerView
    }

    func updateFrame(_ image: CGImage) {
        containerView.updateFrame(image)
    }
}

private final class CameraBubbleView: NSView {
    private let imageLayer = CALayer()
    private var isCircle: Bool
    private let onToggleShape: (Bool) -> Void
    private var mouseDownScreenPoint: CGPoint = .zero
    private var windowDownOrigin: CGPoint = .zero
    private var didDrag = false

    init(frame: NSRect, isCircle: Bool, onToggleShape: @escaping (Bool) -> Void) {
        self.isCircle = isCircle
        self.onToggleShape = onToggleShape
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.borderWidth = 2.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        layer?.backgroundColor = NSColor.black.cgColor

        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.frame = bounds
        imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        imageLayer.transform = CATransform3DMakeScale(-1, 1, 1) // зеркальное отображение
        layer?.addSublayer(imageLayer)
        applyShape(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateFrame(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        CATransaction.commit()
    }

    private func applyShape(animated: Bool) {
        let radius: CGFloat = isCircle ? bounds.width / 2.0 : 22.0
        if animated {
            let anim = CABasicAnimation(keyPath: "cornerRadius")
            anim.fromValue = layer?.cornerRadius ?? radius
            anim.toValue = radius
            anim.duration = 0.18
            layer?.add(anim, forKey: "cornerRadius")
        }
        layer?.cornerRadius = radius
    }

    override func mouseDown(with event: NSEvent) {
        didDrag = false
        mouseDownScreenPoint = NSEvent.mouseLocation
        windowDownOrigin = window?.frame.origin ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let dx = current.x - mouseDownScreenPoint.x
        let dy = current.y - mouseDownScreenPoint.y
        if hypot(dx, dy) > 3 {
            didDrag = true
            window?.setFrameOrigin(CGPoint(x: windowDownOrigin.x + dx, y: windowDownOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag {
            isCircle.toggle()
            applyShape(animated: true)
            onToggleShape(isCircle)
        }
    }
}
