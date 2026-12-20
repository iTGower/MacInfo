import Foundation
import AppKit
import SwiftUI
import Combine
private final class KeyableOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
@MainActor
final class ScreenDrawOverlayController: ObservableObject {
    static let shared = ScreenDrawOverlayController()
    @Published var isActive: Bool = false
    @Published var isClickThrough: Bool = false
    private var overlayPanel: NSPanel?
    private var toolbarPanel: NSPanel?
    private var escMonitor: Any?
    private init() {}
    func toggle() { isActive ? stop() : start() }
    func start() {
        stop()
        guard let screen = NSScreen.main else { return }
        for w in NSApp.windows where w.isVisible && w.level == .normal && !(w is NSPanel) {
            let typeName = String(describing: type(of: w))
            if !typeName.contains("StatusBar") && !typeName.contains("MenuBarExtra") {
                w.orderOut(nil)
            }
        }
        isActive = true
        isClickThrough = false
        let canvas = KeyableOverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        canvas.level = .screenSaver
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.hasShadow = false
        canvas.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        canvas.contentView = NSHostingView(rootView: LiveScreenDrawCanvasView(controller: self))
        canvas.orderFrontRegardless()
        overlayPanel = canvas

        let barRect = NSRect(x: screen.visibleFrame.midX - 280, y: screen.visibleFrame.minY + 24, width: 560, height: 96)
        let bar = NSPanel(contentRect: barRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bar.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 5)
        bar.isOpaque = false
        bar.backgroundColor = .clear
        bar.isMovableByWindowBackground = true
        bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        bar.contentView = NSHostingView(rootView: LiveScreenDrawToolbarView(controller: self))
        bar.orderFrontRegardless()
        toolbarPanel = bar

        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            if ev.keyCode == 53 { Task { @MainActor in self?.stop() } }
        }
    }
    func activateCanvasForText() {
        NSApp.activate(ignoringOtherApps: true)
        overlayPanel?.makeKeyAndOrderFront(nil)
    }
    func saveSnapshot() {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/MacInfo", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let dst = folder.appendingPathComponent("LiveDraw_\(fmt.string(from: Date())).png")
        toolbarPanel?.orderOut(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = Array(arrayLiteral: "-x", dst.path)
            try? p.run()
            p.waitUntilExit()
            self.toolbarPanel?.orderFrontRegardless()
            if FileManager.default.fileExists(atPath: dst.path) {
                ScreenshotEditorController.shared.handleNewScreenshot(at: dst)
            }
        }
    }
    func setClickThrough(_ enabled: Bool) {
        isClickThrough = enabled
        overlayPanel?.ignoresMouseEvents = enabled
    }
    func stop() {
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
        overlayPanel?.close(); overlayPanel = nil
        toolbarPanel?.close(); toolbarPanel = nil
        isActive = false
        isClickThrough = false
    }
}
private struct LiveStroke: Identifiable {
    let id = UUID()
    var tool: String
    var points: Array<CGPoint>
    var color: Color
    var width: CGFloat
    var text: String = ""
    var fontSize: CGFloat = 18
    var fontDesign: String = "default"
    var isBold: Bool = true
    var isItalic: Bool = false
    var hasPill: Bool = true
}
private struct LiveScreenDrawToolbarView: View {
    @ObservedObject var controller: ScreenDrawOverlayController
    @AppStorage("macinfo_livedraw_tool") private var tool: String = "pen"
    @AppStorage("macinfo_livedraw_color") private var colorName: String = "red"
    @AppStorage("macinfo_livedraw_fontsize") private var fontSize: Double = 18
    @AppStorage("macinfo_livedraw_fontdesign") private var fontDesign: String = "default"
    @AppStorage("macinfo_livedraw_bold") private var isBold: Bool = true
    @AppStorage("macinfo_livedraw_italic") private var isItalic: Bool = false
    @AppStorage("macinfo_livedraw_pill") private var hasPill: Bool = true

    private let fontSizes: [Double] = [14.0, 18.0, 24.0, 32.0]
    private let fontDesigns: [(id: String, title: String)] = [
        ("default", "Sans"),
        ("rounded", "Round"),
        ("monospaced", "Mono"),
        ("serif", "Serif")
    ]
    private let tools: [(id: String, icon: String)] = [
        ("pen", "pencil.tip"),
        ("arrow", "arrow.up.right"),
        ("rect", "rectangle"),
        ("text", "textformat"),
        ("eraser", "eraser")
    ]
    private let colors: [(id: String, color: Color)] = [
        ("red", .red),
        ("yellow", .yellow),
        ("green", .green),
        ("blue", .blue)
    ]

    var body: some View {
        VStack(spacing: 6) {
            if tool == "text" && !controller.isClickThrough {
                textOptionsBar
            }
            mainToolbar
        }
    }

    private var textOptionsBar: some View {
        HStack(spacing: 6) {
            ForEach(fontSizes, id: \.self) { sz in
                Button { fontSize = sz } label: {
                    Text("\(Int(sz))")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(fontSize == sz ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(fontSize == sz ? .white : .primary)
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 14)

            ForEach(fontDesigns, id: \.id) { d in
                Button { fontDesign = d.id } label: {
                    Text(d.title)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(fontDesign == d.id ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(fontDesign == d.id ? .white : .primary)
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 14)

            Button { isBold.toggle() } label: {
                Text("B")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(isBold ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(isBold ? .white : .primary)
            }
            .buttonStyle(.plain)

            Button { isItalic.toggle() } label: {
                Text("I")
                    .font(.system(size: 12).italic())
                    .frame(width: 22, height: 22)
                    .background(isItalic ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(isItalic ? .white : .primary)
            }
            .buttonStyle(.plain)

            Button { hasPill.toggle() } label: {
                Image(systemName: hasPill ? "rectangle.fill" : "rectangle.dashed")
                    .font(.system(size: 11))
                    .frame(width: 24, height: 22)
                    .background(hasPill ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(hasPill ? .white : .primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThickMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))
    }

    private var mainToolbar: some View {
        HStack(spacing: 8) {
            ForEach(tools, id: \.id) { item in
                let isSelected = tool == item.id && !controller.isClickThrough
                Button {
                    tool = item.id
                    controller.setClickThrough(false)
                } label: {
                    Image(systemName: item.icon)
                        .frame(width: 26, height: 26)
                        .background(isSelected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(isSelected ? .white : .primary)
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 18)

            ForEach(colors, id: \.id) { item in
                Circle()
                    .fill(item.color)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.white, lineWidth: colorName == item.id ? 2 : 0))
                    .onTapGesture {
                        colorName = item.id
                        controller.setClickThrough(false)
                    }
            }

            Divider().frame(height: 18)

            actionButtons
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThickMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button { controller.setClickThrough(!controller.isClickThrough) } label: {
            Image(systemName: controller.isClickThrough ? "cursorarrow.click.2" : "hand.raised")
                .frame(width: 26, height: 26)
                .background(controller.isClickThrough ? Color.orange : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(controller.isClickThrough ? .white : .primary)
        }
        .buttonStyle(.plain)

        Button { NotificationCenter.default.post(name: Notification.Name("MacInfoLiveDrawUndo"), object: nil) } label: {
            Image(systemName: "arrow.uturn.backward").frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)

        Button { NotificationCenter.default.post(name: Notification.Name("MacInfoLiveDrawClear"), object: nil) } label: {
            Image(systemName: "trash").frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)

        Button { controller.saveSnapshot() } label: {
            Image(systemName: "square.and.arrow.down").foregroundStyle(.green).frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)

        Button { controller.stop() } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.title3)
        }
        .buttonStyle(.plain)
    }
}
private struct LiveScreenDrawCanvasView: View {
    @ObservedObject var controller: ScreenDrawOverlayController
    @State private var strokes: Array<LiveStroke> = Array()
    @State private var activeStroke: LiveStroke?
    @State private var editingTextPos: CGPoint?
    @State private var editingText: String = ""
    @State private var editingColor: Color = .red
    @FocusState private var isTextFocused: Bool
    private func resolveColor(_ name: String) -> Color {
        name == "yellow" ? .yellow : (name == "green" ? .green : (name == "blue" ? .blue : .red))
    }
    private func resolveFont(size: CGFloat, design: String, bold: Bool, italic: Bool) -> Font {
        let d: Font.Design = (design == "rounded" ? .rounded : (design == "monospaced" ? .monospaced : (design == "serif" ? .serif : .default)))
        var f = Font.system(size: size, weight: bold ? .bold : .regular, design: d)
        if italic { f = f.italic() }
        return f
    }
    private func eraseAt(_ pt: CGPoint) {
        let hitRadius: CGFloat = 20
        strokes.removeAll { s in
            if s.tool == "text", let c = s.points.first {
                let halfW = max(50, CGFloat(s.text.count) * s.fontSize * 0.32)
                let rect = CGRect(x: c.x - halfW, y: c.y - s.fontSize, width: halfW * 2, height: s.fontSize * 2)
                return rect.insetBy(dx: -10, dy: -10).contains(pt)
            }
            if s.tool == "rect", let a = s.points.first, let b = s.points.last {
                let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                return r.insetBy(dx: -hitRadius, dy: -hitRadius).contains(pt) && !r.insetBy(dx: hitRadius, dy: hitRadius).contains(pt)
            }
            for i in 0..<max(0, s.points.count - 1) {
                let a = s.points[i], b = s.points[i + 1]
                let dx = b.x - a.x, dy = b.y - a.y
                let lenSq = dx * dx + dy * dy
                let t = lenSq > 0 ? max(0, min(1, ((pt.x - a.x) * dx + (pt.y - a.y) * dy) / lenSq)) : 0
                let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
                if hypot(pt.x - proj.x, pt.y - proj.y) <= hitRadius { return true }
            }
            return false
        }
    }
    private func commitText() {
        let trimmed = editingText.trimmingCharacters(in: .whitespacesAndNewlines)
        let ud = UserDefaults.standard
        let sz = CGFloat(ud.double(forKey: "macinfo_livedraw_fontsize") == 0 ? 18 : ud.double(forKey: "macinfo_livedraw_fontsize"))
        let des = ud.string(forKey: "macinfo_livedraw_fontdesign") ?? "default"
        let bold = ud.object(forKey: "macinfo_livedraw_bold") as? Bool ?? true
        let italic = ud.bool(forKey: "macinfo_livedraw_italic")
        let pill = ud.object(forKey: "macinfo_livedraw_pill") as? Bool ?? true
        if let pos = editingTextPos, !trimmed.isEmpty {
            strokes.append(LiveStroke(tool: "text", points: Array(arrayLiteral: pos), color: editingColor, width: 4, text: trimmed, fontSize: sz, fontDesign: des, isBold: bold, isItalic: italic, hasPill: pill))
        }
        editingTextPos = nil; editingText = ""; isTextFocused = false
    }
    var body: some View {
        let ud = UserDefaults.standard
        let curSize = CGFloat(ud.double(forKey: "macinfo_livedraw_fontsize") == 0 ? 18 : ud.double(forKey: "macinfo_livedraw_fontsize"))
        let curDes = ud.string(forKey: "macinfo_livedraw_fontdesign") ?? "default"
        let curBold = ud.object(forKey: "macinfo_livedraw_bold") as? Bool ?? true
        let curItalic = ud.bool(forKey: "macinfo_livedraw_italic")
        let curPill = ud.object(forKey: "macinfo_livedraw_pill") as? Bool ?? true
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                let all = strokes + (activeStroke != nil ? Array(arrayLiteral: activeStroke!) : Array())
                for s in all where s.tool != "text" {
                    guard let first = s.points.first else { continue }
                    if s.tool == "pen" {
                        var p = Path(); p.move(to: first)
                        for pt in s.points.dropFirst() { p.addLine(to: pt) }
                        ctx.stroke(p, with: .color(s.color), style: StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round))
                    } else if let last = s.points.last {
                        let r = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
                        if s.tool == "rect" {
                            ctx.stroke(Path(roundedRect: r, cornerRadius: 6), with: .color(s.color), lineWidth: s.width)
                        } else if s.tool == "arrow" {
                            var p = Path(); p.move(to: first); p.addLine(to: last)
                            let ang = atan2(last.y - first.y, last.x - first.x)
                            let head: CGFloat = 16
                            p.move(to: last); p.addLine(to: CGPoint(x: last.x - head * cos(ang - .pi / 6), y: last.y - head * sin(ang - .pi / 6)))
                            p.move(to: last); p.addLine(to: CGPoint(x: last.x - head * cos(ang + .pi / 6), y: last.y - head * sin(ang + .pi / 6)))
                            ctx.stroke(p, with: .color(s.color), style: StrokeStyle(lineWidth: s.width, lineCap: .round))
                        }
                    }
                }
            }
            ForEach(strokes.filter { $0.tool == "text" }) { item in
                if let pt = item.points.first {
                    Text(item.text)
                        .font(resolveFont(size: item.fontSize, design: item.fontDesign, bold: item.isBold, italic: item.isItalic))
                        .foregroundStyle(item.hasPill ? (item.color == .yellow ? .black : .white) : item.color)
                        .padding(.horizontal, item.hasPill ? 10 : 4).padding(.vertical, item.hasPill ? 5 : 2)
                        .background(item.hasPill ? item.color : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(item.hasPill ? 0.25 : 0.75), radius: item.hasPill ? 4 : 2, y: 1)
                        .position(pt)
                }
            }
            if let pos = editingTextPos {
                TextField("Текст…", text: $editingText).textFieldStyle(.plain)
                    .font(resolveFont(size: curSize, design: curDes, bold: curBold, italic: curItalic))
                    .foregroundStyle(curPill ? (editingColor == .yellow ? .black : .white) : editingColor)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .frame(minWidth: 150, maxWidth: 460)
                    .background(curPill ? editingColor : Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white, lineWidth: 1.5))
                    .focused($isTextFocused).onSubmit { commitText() }.position(pos)
            }
        }
        .background(Color.black.opacity(controller.isClickThrough ? 0.001 : 0.02))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    let tool = UserDefaults.standard.string(forKey: "macinfo_livedraw_tool") ?? "pen"
                    let col = resolveColor(UserDefaults.standard.string(forKey: "macinfo_livedraw_color") ?? "red")
                    if tool == "eraser" { eraseAt(val.location); return }
                    if tool == "text" { return }
                    if editingTextPos != nil { commitText() }
                    if activeStroke == nil {
                        activeStroke = LiveStroke(tool: tool, points: Array(arrayLiteral: val.startLocation, val.location), color: col, width: 4)
                    } else {
                        if tool == "pen" { activeStroke?.points.append(val.location) }
                        else { activeStroke?.points = Array(arrayLiteral: val.startLocation, val.location) }
                    }
                }
                .onEnded { val in
                    let tool = UserDefaults.standard.string(forKey: "macinfo_livedraw_tool") ?? "pen"
                    let col = resolveColor(UserDefaults.standard.string(forKey: "macinfo_livedraw_color") ?? "red")
                    if tool == "eraser" { eraseAt(val.location); return }
                    if tool == "text" {
                        if editingTextPos != nil { commitText() }
                        editingColor = col; editingText = ""; editingTextPos = val.location
                        controller.activateCanvasForText()
                        DispatchQueue.main.async { isTextFocused = true }
                        return
                    }
                    if let done = activeStroke { strokes.append(done) }
                    activeStroke = nil
                }
        )
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MacInfoLiveDrawClear"))) { _ in editingTextPos = nil; strokes.removeAll() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MacInfoLiveDrawUndo"))) { _ in
            if editingTextPos != nil { editingTextPos = nil; return }
            if !strokes.isEmpty { strokes.removeLast() }
        }
    }
}
