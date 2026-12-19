import Foundation
import Combine
import AppKit
import SwiftUI
import AVKit
@MainActor
final class VideoEditorController: ObservableObject {
    static let shared = VideoEditorController()
    private let quickCardTimeout: TimeInterval = 15 // 0 = не закрывать автоматически
    private var quickCardWindow: NSPanel?
    private var quickDismissTask: Task<Void, Never>?
    private var isHoveringQuickCard = false
    private var editorWindow: NSWindow?
    private init() {}
    func handleNewVideo(at url: URL) {
        let showCard = UserDefaults.standard.object(forKey: "macinfo_show_quick_shot_card") as? Bool ?? true
        guard showCard else { return }
        Task { @MainActor [weak self] in
            let thumb = await VideoProcessingTools.firstFrame(of: url)
            self?.presentQuickCard(for: url, thumbnail: thumb)
        }
    }
    func presentQuickCard(for url: URL, thumbnail: NSImage?) {
        quickCardWindow?.close()
        quickDismissTask?.cancel()
        isHoveringQuickCard = false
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
        let view = QuickVideoCardView(
            thumbnail: thumbnail,
            fileURL: url,
            onEdit: { [weak self] in self?.dismissQuickCard(); Task { @MainActor in self?.openEditor(for: url) } },
            onExportGIF: { [weak self] in
                Task { @MainActor in
                    let dur = await VideoProcessingTools.duration(of: url)
                    if let gif = await VideoProcessingTools.exportGIF(sourceURL: url, startSec: 0, endSec: min(dur, 15)) {
                        NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: gif))
                    }
                    self?.dismissQuickCard()
                }
            },
            onSRT: { [weak self] in
                Task { @MainActor in
                    if case .success(let srt) = await VideoProcessingTools.generateSRT(sourceURL: url) {
                        NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: srt))
                    }
                    self?.dismissQuickCard()
                }
            },
            onDelete: { [weak self] in
                NSWorkspace.shared.recycle(Array(arrayLiteral: url), completionHandler: nil)
                self?.dismissQuickCard()
            },
            onClose: { [weak self] in self?.dismissQuickCard() }
        )
        panel.contentView = NSHostingView(rootView: view)
        panel.orderFrontRegardless()
        quickCardWindow = panel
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
    func openFromFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Array(arrayLiteral: .movie, .mpeg4Movie, .quickTimeMovie, .avi)
        panel.allowsMultipleSelection = false
        let moviesDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MacInfo")
        if FileManager.default.fileExists(atPath: moviesDir.path) {
            panel.directoryURL = moviesDir
        }
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            openEditor(for: url)
        }
    }

    func openEditor(for url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        editorWindow?.close()
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 640), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        win.title = "MacInfo — \(url.lastPathComponent)"
        win.center()
        win.isReleasedWhenClosed = false
        let view = VideoEditorView(sourceURL: url) { [weak win] in win?.close() }
        win.contentView = NSHostingView(rootView: view)
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        editorWindow = win
    }
}
private struct QuickVideoCardView: View {
    let thumbnail: NSImage?
    let fileURL: URL
    let onEdit: () -> Void
    let onExportGIF: () -> Void
    let onSRT: () -> Void
    let onDelete: () -> Void
    let onClose: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFit().frame(height: 118)
                    } else {
                        RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.6)).frame(height: 118)
                    }
                    Image(systemName: "play.circle.fill").font(.system(size: 32)).foregroundStyle(.white.opacity(0.9))
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onTapGesture { onEdit() }
                .onDrag { NSItemProvider(contentsOf: fileURL) ?? NSItemProvider() }
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(.white, .black.opacity(0.65))
                }.buttonStyle(.plain).padding(5)
            }
            HStack(spacing: 6) {
                Button(action: onEdit) {
                    Label { Text(L("Редактор")) } icon: { Image(systemName: "scissors") }
                        .font(.system(size: 11, weight: .semibold))
                }.buttonStyle(.borderedProminent).controlSize(.small)
                Button(action: onExportGIF) { Text("GIF").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.bordered).controlSize(.small)
                Button(action: onSRT) { Text("SRT").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.bordered).controlSize(.small)
                Spacer()
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(10)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.15), lineWidth: 1))
        .onHover { VideoEditorController.shared.setQuickCardHovering($0) }
    }
}
private struct NativeMacVideoPlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

private struct OscilloscopeTrackCanvas: View {
    let samples: [Float]
    let totalDuration: Double
    let segments: [VideoSegment]
    let isTrackMuted: Bool
    let baseColor: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let midY = h * 0.5
            let count = samples.count
            guard count > 1, w > 2 else { return }

            let stepX = w / CGFloat(count - 1)
            var topPoints: [CGPoint] = []
            var bottomPoints: [CGPoint] = []
            topPoints.reserveCapacity(count)
            bottomPoints.reserveCapacity(count)

            for i in 0..<count {
                let x = CGFloat(i) * stepX
                let amp = max(0.06, min(1.0, CGFloat(samples[i])))
                let halfH = amp * (midY - 1.5)
                topPoints.append(CGPoint(x: x, y: midY - halfH))
                bottomPoints.append(CGPoint(x: x, y: midY + halfH))
            }

            var wavePath = Path()
            wavePath.move(to: topPoints[0])
            for pt in topPoints.dropFirst() { wavePath.addLine(to: pt) }
            for pt in bottomPoints.reversed() { wavePath.addLine(to: pt) }
            wavePath.closeSubpath()

            // Базовая осциллограмма (серым для вырезанных или выключенных областей)
            ctx.fill(wavePath, with: .color(Color.secondary.opacity(0.3)))
            ctx.stroke(wavePath, with: .color(Color.secondary.opacity(0.45)), lineWidth: 0.7)

            // Активные сегменты поверх цветной заливкой и контуром
            if !isTrackMuted {
                for seg in segments {
                    let x1 = CGFloat(seg.start / max(0.1, totalDuration)) * w
                    let x2 = CGFloat(seg.end / max(0.1, totalDuration)) * w
                    let clipRect = CGRect(x: x1, y: 0, width: max(0, x2 - x1), height: h)
                    ctx.drawLayer { layer in
                        layer.clip(to: Path(clipRect))
                        layer.fill(wavePath, with: .color(baseColor.opacity(0.45)))
                        layer.stroke(wavePath, with: .color(baseColor), lineWidth: 1.0)
                    }
                }
            }
        }
    }
}

struct VideoEditorView: View {
    @State private var ai = LocalAIService.shared
    @State private var aiTranslatingSRT = false
    let sourceURL: URL
    let onDone: () -> Void
    @State private var currentURL: URL
    @State private var player: AVPlayer
    @State private var totalDuration: Double = 1.0
    @State private var currentTime: Double = 0.0
    @State private var frames: [NSImage] = []
    @State private var waveforms: [[Float]] = []
    @State private var segments: [VideoSegment] = []
    @State private var speed: Double = 1.0
    @State private var mutedTracks: Set<Int> = []
    @State private var srtLocale: String = ""
    @State private var isExporting: Bool = false
    @State private var statusText: String?
    @State private var isErrorStatus: Bool = false
    init(sourceURL: URL, onDone: @escaping () -> Void) {
        self.sourceURL = sourceURL
        self.onDone = onDone
        _currentURL = State(initialValue: sourceURL)
        _player = State(initialValue: AVPlayer(url: sourceURL))
    }
    var body: some View {
        VStack(spacing: 0) {
            NativeMacVideoPlayer(player: player).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
            Divider()
            VStack(spacing: 10) {
                // Панель ножниц и активных клипов
                HStack(spacing: 8) {
                    Button { splitAtPlayhead() } label: {
                        Label { Text(L("Разрезать")) } icon: { Image(systemName: "scissors") }
                    }.buttonStyle(.borderedProminent).controlSize(.small)
                    Text(formatSec(currentTime)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(segments.enumerated()), id: \.element.id) { idx, seg in
                                HStack(spacing: 4) {
                                    Text("#\(idx + 1) \(formatSec(seg.start))–\(formatSec(seg.end))").font(.caption2.monospacedDigit())
                                    if segments.count > 1 {
                                        Button { segments.removeAll { $0.id == seg.id } } label: {
                                            Image(systemName: "xmark.circle.fill").font(.caption2)
                                        }.buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.yellow.opacity(0.22), in: Capsule())
                                .onTapGesture { seekTo(seg.start) }
                            }
                        }
                    }
                    Spacer()
                }
                // Визуальная раскадровка (Filmstrip) с жёлтой рамкой обрезки и красным курсором
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let leftX = CGFloat((segments.first?.start ?? 0) / max(0.1, totalDuration)) * w
                    let rightX = CGFloat((segments.last?.end ?? totalDuration) / max(0.1, totalDuration)) * w
                    let playX = CGFloat(currentTime / max(0.1, totalDuration)) * w
                    ZStack(alignment: .leading) {
                        HStack(spacing: 0) {
                            ForEach(Array(frames.enumerated()), id: \.offset) { _, img in
                                Image(nsImage: img).resizable().scaledToFill()
                                    .frame(width: w / CGFloat(max(1, frames.count)), height: 48).clipped()
                            }
                        }
                        .background(Color.black.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        // Затемнение отрезанных краёв
                        Rectangle().fill(Color.black.opacity(0.55)).frame(width: max(0, leftX), height: 48)
                        Rectangle().fill(Color.black.opacity(0.55)).frame(width: max(0, w - rightX), height: 48).offset(x: rightX)
                        // Жёлтая рамка активного диапазона с ручками
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.yellow, lineWidth: 3)
                            .frame(width: max(12, rightX - leftX), height: 48)
                            .offset(x: leftX)
                        // Левая ручка обрезки
                        RoundedRectangle(cornerRadius: 3).fill(Color.yellow).frame(width: 10, height: 48).offset(x: max(0, leftX - 2))
                            .gesture(DragGesture().onChanged { val in
                                guard !segments.isEmpty else { return }
                                let sec = max(0, min((segments[0].end - 0.15), Double(val.location.x / w) * totalDuration))
                                segments[0].start = sec; seekTo(sec)
                            })
                        // Правая ручка обрезки
                        RoundedRectangle(cornerRadius: 3).fill(Color.yellow).frame(width: 10, height: 48).offset(x: min(w - 10, rightX - 8))
                            .gesture(DragGesture().onChanged { val in
                                guard !segments.isEmpty else { return }
                                let lastIdx = segments.count - 1
                                let sec = min(totalDuration, max(segments[lastIdx].start + 0.15, Double(val.location.x / w) * totalDuration))
                                segments[lastIdx].end = sec; seekTo(sec)
                            })
                        // Красный курсор воспроизведения (Playhead)
                        Rectangle().fill(Color.red).frame(width: 2, height: 54).offset(x: min(w - 2, max(0, playX)))
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { val in
                        let sec = min(totalDuration, max(0, Double(val.location.x / w) * totalDuration))
                        seekTo(sec)
                    })
                }
                .frame(height: 52)
                waveformTrackView
                HStack(spacing: 16) {
                    HStack(spacing: 6) {
                        Text(L("Скорость")).font(.caption)
                        Picker("", selection: $speed) {
                            Text("0.5x").tag(0.5); Text("1.0x").tag(1.0); Text("1.25x").tag(1.25); Text("1.5x").tag(1.5); Text("2.0x").tag(2.0)
                        }.labelsHidden().frame(width: 85).onChange(of: speed) { _, val in player.rate = Float(val) }
                    }

                    Picker("", selection: $srtLocale) {
                        Text("SRT: Auto").tag(""); Text("SRT: RU").tag("ru-RU"); Text("SRT: EN").tag("en-US")
                    }.labelsHidden().frame(width: 105)
                    Spacer()
                    if let statusText { Text(statusText).font(.caption).foregroundStyle(isErrorStatus ? Color.orange : Color.green).lineLimit(1) }
                }
                Divider()
                HStack(spacing: 10) {
                    Button {
                        VideoEditorController.shared.openFromFilePanel()
                    } label: {
                        Label { Text(L("Открыть видео…")) } icon: { Image(systemName: "folder.badge.plus") }
                    }
                    .disabled(isExporting)
                    Button {
                        isExporting = true; statusText = nil; isErrorStatus = false
                        Task { @MainActor in
                            if let mp4 = await VideoProcessingTools.exportMP4(sourceURL: currentURL, segments: segments, speed: speed, mutedTrackIndices: mutedTracks) {
                                statusText = mp4.lastPathComponent; NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: mp4))
                            }
                            isExporting = false
                        }
                    } label: { Label { Text(L("Экспорт MP4")) } icon: { Image(systemName: "film") } }.disabled(isExporting)
                    Button {
                        isExporting = true; statusText = nil; isErrorStatus = false
                        let s = segments.first?.start ?? 0; let e = segments.last?.end ?? totalDuration
                        Task { @MainActor in
                            if let gif = await VideoProcessingTools.exportGIF(sourceURL: currentURL, startSec: s, endSec: e) {
                                statusText = gif.lastPathComponent; NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: gif))
                            }
                            isExporting = false
                        }
                    } label: { Label { Text(L("Экспорт GIF")) } icon: { Image(systemName: "sparkles.rectangle.stack") } }.disabled(isExporting)
                    Button {
                        isExporting = true; statusText = nil; isErrorStatus = false
                        Task { @MainActor in
                            let res = await VideoProcessingTools.generateSRT(sourceURL: currentURL, localeID: srtLocale.isEmpty ? nil : srtLocale)
                            switch res {
                            case .success(let srt): isErrorStatus = false; statusText = srt.lastPathComponent; NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: srt))
                            case .failure(let err): isErrorStatus = true; statusText = err.localizedDescription
                            }
                            isExporting = false
                        }
                    } label: { Label { Text(L("Субтитры SRT")) } icon: { Image(systemName: "captions.bubble") } }.disabled(isExporting)
                    Button {
                        isExporting = true; aiTranslatingSRT = true; statusText = nil; isErrorStatus = false
                        Task { @MainActor in
                            defer { isExporting = false; aiTranslatingSRT = false }
                            let baseSRT = currentURL.deletingPathExtension().appendingPathExtension("srt")
                            var sourceSRTURL: URL?
                            if FileManager.default.fileExists(atPath: baseSRT.path) {
                                sourceSRTURL = baseSRT
                            } else {
                                let res = await VideoProcessingTools.generateSRT(sourceURL: currentURL, localeID: srtLocale.isEmpty ? nil : srtLocale)
                                if case .success(let created) = res { sourceSRTURL = created }
                            }

                            guard let srtFile = sourceSRTURL,
                                  let srtContent = try? String(contentsOf: srtFile, encoding: .utf8),
                                  !srtContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                isErrorStatus = true
                                statusText = L("Не удалось получить субтитры для перевода")
                                return
                            }

                            let prompt = "Ты профессиональный переводчик субтитров. Переведи текст субтитров SRT (если текст на иностранном — на русский, если на русском — на английский). Строго сохраняй номера блоков и таймкоды (00:00:00,000 --> 00:00:00,000), не добавляй пояснений."
                            do {
                                let translated = try await ai.ask(systemPrompt: prompt, userContent: srtContent)
                                let outURL = currentURL.deletingPathExtension().appendingPathExtension("AI.srt")
                                try translated.write(to: outURL, atomically: true, encoding: .utf8)
                                isErrorStatus = false
                                statusText = outURL.lastPathComponent
                                NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: outURL))
                            } catch {
                                isErrorStatus = true
                                statusText = error.localizedDescription
                            }
                        }
                    } label: {
                        Label {
                            Text(aiTranslatingSRT ? L("AI-перевод…") : L("AI-перевод SRT"))
                        } icon: {
                            Image(systemName: "sparkles")
                        }
                    }
                    .disabled(isExporting || ai.installedModels.isEmpty)
                    Spacer()
                    if isExporting { ProgressView().controlSize(.small) }
                    Button {
                        isExporting = true; statusText = nil; isErrorStatus = false
                        Task { @MainActor in
                            if let mp4 = await VideoProcessingTools.exportMP4(sourceURL: currentURL, segments: segments, speed: speed, mutedTrackIndices: mutedTracks) {
                                statusText = mp4.lastPathComponent
                                NSWorkspace.shared.activateFileViewerSelecting(Array(arrayLiteral: mp4))
                            }
                            isExporting = false
                        }
                    } label: { Label { Text(L("Сохранить")) } icon: { Image(systemName: "square.and.arrow.down") } }
                    .disabled(isExporting)
                    Button(action: onDone) { Text(L("Готово")) }.buttonStyle(.borderedProminent)
                }
            }.padding(14).background(Color(nsColor: .windowBackgroundColor))
        }
        .task {
            let dur = await VideoProcessingTools.duration(of: sourceURL)
            totalDuration = dur
            if segments.isEmpty { segments = Array(arrayLiteral: VideoSegment(start: 0, end: dur)) }
            frames = await VideoProcessingTools.filmstrip(of: sourceURL, count: 16)
            waveforms = await VideoProcessingTools.audioWaveforms(of: sourceURL, samples: 260)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                currentTime = max(0, CMTimeGetSeconds(player.currentTime()))
            }
        }
        .onDisappear { player.pause() }
    }
    private func seekTo(_ sec: Double) {
        currentTime = sec
        player.seek(to: CMTime(seconds: sec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    private func splitAtPlayhead() {
        let t = currentTime
        guard let idx = segments.firstIndex(where: { t > $0.start + 0.15 && t < $0.end - 0.15 }) else { return }
        let seg = segments[idx]
        segments.replaceSubrange(idx...idx, with: Array(arrayLiteral: VideoSegment(start: seg.start, end: t), VideoSegment(start: t, end: seg.end)))
    }
    @ViewBuilder
    private var waveformTrackView: some View {
        if !waveforms.isEmpty {
            VStack(spacing: 4) {
                ForEach(Array(waveforms.enumerated()), id: \.offset) { trackIdx, track in
                    HStack(spacing: 6) {
                        let isTrackMuted = mutedTracks.contains(trackIdx)
                        Button {
                            if isTrackMuted { mutedTracks.remove(trackIdx) } else { mutedTracks.insert(trackIdx) }
                            applyTrackMutesToPlayer()
                        } label: {
                            Image(systemName: trackIdx == 0
                                  ? (isTrackMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                  : (isTrackMuted ? "mic.slash.fill" : "mic.fill"))
                                .font(.system(size: 11))
                                .foregroundStyle(isTrackMuted ? Color.secondary : (trackIdx == 0 ? Color.cyan : Color.green))
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        GeometryReader { wGeo in
                            let ww = max(1, wGeo.size.width)
                            let playX = CGFloat(currentTime / max(0.1, totalDuration)) * ww
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08))
                                OscilloscopeTrackCanvas(
                                    samples: track,
                                    totalDuration: totalDuration,
                                    segments: segments,
                                    isTrackMuted: mutedTracks.contains(trackIdx),
                                    baseColor: trackIdx == 0 ? .cyan : .green
                                )
                                .padding(.horizontal, 2)
                                Rectangle().fill(Color.red).frame(width: 2, height: 22).offset(x: min(ww - 2, max(0, playX)))
                            }
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { val in
                                seekTo(min(totalDuration, max(0, Double(val.location.x / ww) * totalDuration)))
                            })
                        }
                        .frame(height: 22)
                    }
                }
            }
        }
    }

    private func applyTrackMutesToPlayer() {
        guard let item = player.currentItem else { return }
        let audioItems = item.tracks.filter { $0.assetTrack?.mediaType == .audio }
        for (idx, trackItem) in audioItems.enumerated() {
            trackItem.isEnabled = !mutedTracks.contains(idx)
        }
    }

    private func formatSec(_ s: Double) -> String {
        let m = Int(s) / 60; let sec = s - Double(m * 60)
        return String(format: "%02d:%04.1f", m, sec)
    }
}
